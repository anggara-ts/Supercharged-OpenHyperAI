-- Pure rules of the wave watch (#333, bots/lib/systems/wave_watch.lua) and the farm's lane-over-camp choice
-- (mode_farm_generic.lua). No bot API calls: tests/test_wave_watch_rules.lua runs them with plain numbers.
local Rules = {}

-- Tower attack range 700 (npc_units.txt npc_dota_goodguys_tower1_*: AttackRange; unverified here, as in other
-- tower-range checks of this repo). A wave reaches the tower when it is this close.
Rules.TOWER_RANGE = 700
-- Lane creep move speed when no creep answers GetCurrentMovementSpeed (325 in npc_units.txt; unverified here).
Rules.DEFAULT_CREEP_SPEED = 325
Rules.ETA_MAX = 15 -- a wave that reaches our T1/T2 within this many seconds is watched
Rules.MIN_CREEPS = 4 -- creeps that make a wave worth a hero (a siege creep alone also does)
Rules.ALLY_RADIUS = 2000 -- an allied hero this close to the wave already handles it
Rules.WALK_TP = 20 -- walks longer than this many seconds use the TP when it is ready
-- TP scroll: channel plus cast, in seconds (a channel of about 3s; unverified, not read from the game data). Travel
-- adds the walk from the tower.
Rules.TP_SECONDS = 4
Rules.ACK_SECONDS = 2 -- the picked bot must take the claim in its farm desire within this time
Rules.BUSY_SECONDS = 6 -- a claimer doing something else this long (and not at the wave) gives the claim up
Rules.CLAIM_MAX = 40 -- a claim ends after this many seconds whatever happened
Rules.SKIP_SECONDS = 20 -- a bot that gave up a claim is not picked for that lane again this long
Rules.AT_WAVE = 1600 -- a claimer this close to the wave is on the job whatever its mode
Rules.LANE_NEAR = 4500 -- a lane wave this close beats a camp for a core
Rules.LANE_SLACK = 1500 -- or one at most this much farther than the camp
Rules.LANE_HOLD = 4 -- seconds a lane-over-camp choice is kept
-- A claimer must arrive within the wave's eta plus this many seconds (#333, game 100: Death Prophet t=797 and Lina
-- t=916 were picked 12000+ away for a wave 3-8s from the tower, their TP on cooldown, and walked 40s while the tower
-- was hit). Past that the tower has taken the wave and the defend mode answers it. A choice, not game data.
Rules.ARRIVE_SLACK = 10
-- Allies within this distance of the Roshan pit are in the gather (mode_roshan_generic.lua RoshanGather's ring).
Rules.GATHER_RING = 1800

-- Seconds until a wave dist away from the tower reaches its attack range, at speed (nil or 0: the default speed).
function Rules.Eta(dist, speed)
	if speed == nil or speed <= 0 then
		speed = Rules.DEFAULT_CREEP_SPEED
	end
	return math.max(0, (dist or 0) - Rules.TOWER_RANGE) / speed
end

-- Is the wave a threat a hero should go to? w = {
--   creeps   enemy lane creeps seen in the wave
--   siege    a siege creep among them
--   own      our lane creeps standing against it
--   eta      seconds until it reaches the tower's range (Rules.Eta)
--   allies   allied heroes within Rules.ALLY_RADIUS of it
--   seen     enemy heroes seen near it (last seen, or the danger map's seen danger)
--   danger   the farm's danger skip for the spot (DangerMap.FarmSkip as a lane wave; nil: none)
--   farSide  the wave is on the enemy half (DangerMap.FarSide)
-- }
-- Returns true, or false and the reason: small | held | far | far-side | ally | heroes | danger.
function Rules.WaveThreat(w)
	local creeps = w.creeps or 0
	if creeps < Rules.MIN_CREEPS and not (w.siege and creeps >= 1) then
		return false, "small"
	end
	-- Our own wave fighting it as an equal is the normal lane; only a wave that wins (or walks alone) needs a hero.
	if (w.own or 0) * 2 > creeps then
		return false, "held"
	end
	if (w.eta or math.huge) > Rules.ETA_MAX then
		return false, "far"
	end
	if w.farSide then
		return false, "far-side"
	end
	if (w.allies or 0) > 0 then
		return false, "ally"
	end
	if (w.seen or 0) > 0 then
		return false, "heroes"
	end
	if w.danger ~= nil then
		return false, "danger"
	end
	return true, nil
end

-- How a bot gets to the wave: seconds and "walk" or "tp".
--   walkDist   from the bot to the wave
--   speed      the bot's move speed
--   tpReady    its TP scroll can be cast now
--   towerDist  from the TP spot (our tower on that lane) to the wave
--   limit      seconds the bot has (nil: none); a walk longer than this takes a faster TP even under Rules.WALK_TP
function Rules.Travel(walkDist, speed, tpReady, towerDist, limit)
	speed = (speed ~= nil and speed > 0) and speed or 300
	local walk = (walkDist or 0) / speed
	if tpReady and (walk > Rules.WALK_TP or (limit ~= nil and walk > limit)) then
		local tp = Rules.TP_SECONDS + (towerDist or 0) / speed
		if tp < walk then
			return tp, "tp"
		end
	end
	return walk, "walk"
end

-- Who claims the wave. candidates: list of { core = bool, farming = bool (in farm mode), free = bool (no other job),
-- gather = bool (in a Roshan gather that can spare it, Rules.RoshanSpare), secs = travel seconds }. The nearest
-- farming core (pos 1-3), else the nearest free support, else the nearest bot the Roshan gather can spare; a core that
-- is not farming and a busy support are not picked. With eta, a bot that cannot arrive within eta + Rules.ARRIVE_SLACK
-- is not picked either. Returns the index and "core" | "support" | "gather", or nil and "nobody" (no candidate had
-- the role) | "nobody-in-time" (some had, none arrives in time).
local PICK_TIERS = { "core", "support", "gather" }
local function InTier(tier, c)
	if tier == "core" then
		return c.core and c.farming
	elseif tier == "support" then
		return not c.core and c.free
	end
	return c.gather == true
end
function Rules.PickClaimer(candidates, eta)
	local limit = eta ~= nil and eta + Rules.ARRIVE_SLACK or math.huge
	local late = false
	for _, tier in ipairs(PICK_TIERS) do
		local best, bestSecs = nil, math.huge
		for i, c in ipairs(candidates or {}) do
			if InTier(tier, c) then
				local secs = c.secs or math.huge
				if secs > limit then
					late = true
				elseif secs < bestSecs then
					best, bestSecs = i, secs
				end
			end
		end
		if best ~= nil then
			return best, tier
		end
	end
	return nil, late and "nobody-in-time" or "nobody"
end

-- Can a bot in a Roshan gather go to the wave instead? g = {
--   inRoshan   allied bots in the Roshan mode
--   grouped    of them, within Rules.GATHER_RING of the pit
--   min        the gather's minimum (mode_roshan_generic.lua GatherMinimum: 4 early, 3 mid, 2 late game)
--   atPit      this bot is within Rules.GATHER_RING of the pit
--   hit        Roshan has taken damage (the take is on)
-- }
-- Only before the take (#333, game 100 t=1564-1571: five Radiant bots gathered for Roshan with min=4 while the top T2
-- wave walked in; it hit the tower with creeps=8 heroes=0 at t=1597). Once the group has the minimum at the pit, or
-- Roshan is hit, or the bot is at the pit itself, nobody leaves; the others must still make the minimum.
function Rules.RoshanSpare(g)
	if g.hit or g.atPit then
		return false
	end
	local min = g.min or 4
	if (g.grouped or 0) >= min then
		return false
	end
	return (g.inRoshan or 0) - 1 >= min
end

-- Why a claim ends now (nil: it goes on). s = {
--   age        seconds since it was made
--   acked      the claimer took it in its farm desire
--   alive      the claimer is alive
--   onJob      the claimer is in farm mode or defends this lane
--   busyFor    seconds the claimer has not been on the job
--   atWave     the claimer's distance to the wave
--   creepsLeft enemy lane creeps still at the wave (visible ones: the unit list holds no creep in the fog)
--   visible    the wave's spot is in our vision (none left there means gone, not only unseen)
--   towerAlive the tower the wave walks to still stands
--   seen       enemy heroes seen at the wave
-- }
-- Reasons: cleared | tower-lost | dead | no-ack | busy | heroes | timeout.
function Rules.ClaimEnd(s)
	if not s.alive then
		return "dead"
	end
	if not s.towerAlive then
		return "tower-lost"
	end
	if s.acked and (s.creepsLeft or 0) == 0 and (s.visible or (s.atWave or math.huge) <= Rules.AT_WAVE) then
		return "cleared"
	end
	if not s.acked then
		if (s.age or 0) > Rules.ACK_SECONDS then
			return "no-ack"
		end
		return nil
	end
	if (s.seen or 0) > 0 and (s.atWave or math.huge) > Rules.AT_WAVE then
		return "heroes"
	end
	if not s.onJob and (s.atWave or math.huge) > Rules.AT_WAVE and (s.busyFor or 0) >= Rules.BUSY_SECONDS then
		return "busy"
	end
	if (s.age or 0) >= Rules.CLAIM_MAX then
		return "timeout"
	end
	return nil
end

-- Does a core farm the lane wave instead of its camp? l = {
--   creeps     enemy lane creeps seen at the lane front
--   allyOn     another allied hero is at that front
--   waveDist   bot to the lane front
--   campDist   bot to its camp (nil: no camp)
--   finishing  the bot is finishing a camp (its creeps are next to it)
-- }
function Rules.PreferLaneOverCamp(l)
	if (l.creeps or 0) < 2 or l.allyOn or l.finishing then
		return false
	end
	local waveDist = l.waveDist or math.huge
	if waveDist <= Rules.LANE_NEAR then
		return true
	end
	return l.campDist == nil or waveDist <= l.campDist + Rules.LANE_SLACK
end

return Rules
