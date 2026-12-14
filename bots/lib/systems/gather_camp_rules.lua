-- Pure gates for clearing a nearby camp while a wait holds (Roshan gather, and later any
-- Think-side wait that reuses GatherCamp). No bot API. Refs #229 (game 108 ~20:30).
local GatherCampRules = {}

-- Camp must be within this of the wait / rally spot (push GatherAct uses the same radius).
GatherCampRules.RADIUS = 1000
-- Bot is "at" the wait spot once this close (still walking: do not divert to a camp).
GatherCampRules.AT_WAIT = 300
-- Empty camp skipped this long (seconds), and never past the next neutral spawn (MarkedEmpty). Push GatherAct writes
-- the same marks (now + 60).
GatherCampRules.EMPTY_TTL = 60
-- Neutral camps respawn on every full game minute (Dota 2 wiki, Neutral Creeps; not in the npc files, unverified there).
GatherCampRules.SPAWN_PERIOD = 60
-- Re-pick at most this often (seconds).
GatherCampRules.PICK_CACHE = 2
-- A bot that holds outside the pit for the group (grouped < minimum) waits there, not at the rally (#404, game 121
-- live 76:52: Dire held 1,650-1,990 from the pit, never within AT_WAIT of the 900 rally, so no camp was cleared).
-- The hold spot is 1,700 from the pit (RoshanRules.GATHER_OUTSIDE on the open Roshan branches) and a bot standing
-- still up to RADIUS past it counts as holding: 1,700 + 1,000.
GatherCampRules.HOLD_RANGE = 2700
-- "Standing still": moved less than this in the last ~1 s.
GatherCampRules.STILL_MOVE = 150
-- The Roshan gather counts an ally as grouped within this of the pit (RoshanGather in mode_roshan_generic.lua), and
-- the team commit (RoshanTeamCommit) pulls the bots within it. One constant for both, and for the camp limit below.
-- #404 (game 131 live 28:35): with an 1800 ring the bots held 1815-1950 from the pit (the hold spot is 1700 on the
-- open Roshan branches, RoshanRules.GATHER_OUTSIDE, and they stop short of it), each counted a different group
-- (2/5 to 4/5 in the same seconds), and Keeper went in alone. 2100 = the 1700 hold + 400.
GatherCampRules.GROUP_RING = 2100
-- A camp farmer stands up to this far from the camp's centre (GatherCamp.Think walks to 600, then hits creeps
-- around it). Game 131: Huskar and Dazzle cleared camp 3392,-1408 (1,467 from the pit) from 1,809-1,924 of the pit.
GatherCampRules.CAMP_STANDOFF = 600
-- A camp this close to the pit keeps its farmer inside GROUP_RING (GROUP_RING - CAMP_STANDOFF).
GatherCampRules.CAMP_PIT_MAX = GatherCampRules.GROUP_RING - GatherCampRules.CAMP_STANDOFF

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
-- beyond CAMP_PIT_MAX of the pit. spotDist: camp to wait spot; pitDist: camp to pit, nil when no pit is given.
-- Returns inReach, why ("ring": too far from the pit; "reach": too far from the spot).
function GatherCampRules.CampInReach(spotDist, pitDist)
	if pitDist == nil then
		return spotDist <= GatherCampRules.RADIUS, "reach"
	end
	if pitDist > GatherCampRules.CAMP_PIT_MAX then
		return false, "ring"
	end
	return spotDist <= GatherCampRules.RADIUS or pitDist <= GatherCampRules.RADIUS, "reach"
end

-- Whether a camp's empty mark still holds. mark: the time it expires (set + EMPTY_TTL, as GatherCamp.Think and push
-- GatherAct write it), nil when unmarked. A mark ends at the next neutral spawn too: an empty camp is full again on the
-- minute, so a mark left by an earlier push or gather must not hide it (#404, game 131 27:31). Returns held, left
-- (seconds until it ends, 0 when not held).
function GatherCampRules.MarkedEmpty(mark, now)
	if mark == nil or now == nil or now >= mark then
		return false, 0
	end
	local setAt = mark - GatherCampRules.EMPTY_TTL
	local nextSpawn = (math.floor(setAt / GatherCampRules.SPAWN_PERIOD) + 1) * GatherCampRules.SPAWN_PERIOD
	local ends = math.min(mark, nextSpawn)
	if now >= ends then
		return false, 0
	end
	return true, ends - now
end

local function valueOf(v)
	if type(v) == "function" then
		return v()
	end
	return v
end

-- Why a camp is not taken, or nil when it may be. GatherCamp.Pick filters with this, so its log and its choice agree.
-- c: spotDist, pitDist (nil without a pit), ancient, emptyMark, now, allyClearing (an ally is at this camp clearing it
-- right now: it has creeps, whatever this bot's empty mark says), enemySeen, enemyCamp (an enemy camp our wave does not
-- cover). enemySeen and enemyCamp may be functions, called only when the cheaper checks pass.
-- Returns reject ("ring", "reach", "ancient", "empty", "enemy-seen", "enemy-camp" or nil), emptyLeft.
function GatherCampRules.CampReject(c)
	local inReach, reachWhy = GatherCampRules.CampInReach(c.spotDist, c.pitDist)
	if not inReach then
		return reachWhy, 0
	end
	if c.ancient then
		return "ancient", 0
	end
	local empty, emptyLeft = GatherCampRules.MarkedEmpty(c.emptyMark, c.now)
	if empty and not c.allyClearing then
		return "empty", emptyLeft
	end
	if valueOf(c.enemySeen) then
		return "enemy-seen", emptyLeft
	end
	if valueOf(c.enemyCamp) then
		return "enemy-camp", emptyLeft
	end
	return nil, emptyLeft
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
