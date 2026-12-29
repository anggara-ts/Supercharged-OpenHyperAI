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
-- A claimer doing something else this long (and not at the wave) gives the claim up. Until then the claim stays with
-- it and its farm desire asks for it again (#333, game 101: 7 of 14 claims ended why=busy, some after a short other
-- mode; it was 6s). A choice, not game data.
Rules.BUSY_SECONDS = 10
-- A claim has two clocks (#333, game 102: 5 timeouts, every one with towerHit=0; Earth Spirit t=929 was picked for a
-- TP that went out only at t=946, and t=1625 walked 4236; Keeper of the Light t=696 walked 7459): the travel limit,
-- the claimer's travel seconds plus TRAVEL_SLACK, ends a claim whose bot never gets to the wave (why=late), and
-- CLAIM_MAX starts when it gets there (atWave within AT_WAVE; why=timeout). Choices, not game data.
Rules.CLAIM_MAX = 40 -- seconds at the wave
Rules.TRAVEL_SLACK = 20 -- seconds over the claimer's travel time to get there
Rules.SKIP_SECONDS = 20 -- a bot that gave up a claim is not picked for that lane again this long
Rules.AT_WAVE = 1600 -- a claimer this close to the wave is on the job whatever its mode
Rules.LANE_NEAR = 4500 -- a lane wave this close beats a camp for a core
Rules.LANE_SLACK = 1500 -- or one at most this much farther than the camp
Rules.LANE_HOLD = 4 -- seconds a lane-over-camp choice is kept
-- Lane waves near our base (#333, maintainer 2026-12-24 after game 243: "radiant could have push lanes instead of
-- jungling. pick lanes that are closer to the base, that also help defending the lane"). Game 243 after 60:00:
-- Radiant's bots made 138 camp-pick choices against 15 lane-over-camp ones. A wave's depth is its distance to our
-- Ancient. On our half, a wave gets extra slack over the bot's camp and extra reach (Rules.BaseBonus): none at BASE_FAR
-- or more, all of BASE_BONUS at BASE_NEAR or less, linear in between. Our towers' distances to our Ancient, from game
-- 243's TP landings at Radiant towers (`[SHy-TP] tp-land ... tower=tN lane=`, about; Dire's mirror them, with the safe
-- lane at the top): T3 1000-1500; T2 3200 mid, 3800 top, 4900 bot; T1 5500 mid, 6500 top, 10400 bot. BASE_NEAR 5000
-- gives every T2 and the ground behind it the whole bonus. BASE_FAR 9000 is past the mid river (about 8000) and every T1
-- but the safe lane's. With BASE_BONUS 3000, a wave at or past our T2 has 4500 of slack: 6000 away, it beats any camp
-- more than 1500 nearer the bot. Only a camp on the way is taken first. Its reach grows from LANE_REACH to 9000, about
-- 27s of walking at 330 move speed. That is a walk from anywhere in our jungle to our own T2/T3. Choices, not game data.
Rules.LANE_REACH = 6000 -- lane fronts this close are farm candidates (the farm's old cap)
Rules.BASE_NEAR = 5000
Rules.BASE_FAR = 9000
Rules.BASE_BONUS = 3000
-- Among several lane waves in reach, the one nearest our Ancient is farmed (Rules.PickBaseWave). The wave nearest the
-- bot keeps the choice unless the deeper one is at least this much nearer our Ancient, so two waves about as deep don't
-- trade places as they walk (creeps walk 325 a second, so 500 is about 1.5s of walking). A choice.
Rules.DEPTH_MARGIN = 500
-- A lane wave another bot of ours took this recently is left to it (WaveWatch.LaneFarmBy). The bot renews the note every
-- think while it walks to the wave, so 2s covers a missed think and a short other mode. A choice.
Rules.LANE_GOING = 2
-- Two bots that pick one lane wave within this many seconds of each other: the nearer keeps it (Rules.LaneNoteHolds).
-- Later the bot that has it keeps it, so a wave doesn't change hands while its bot walks. A choice.
Rules.LANE_CONTEST = 1
-- A claim that walks because its TP was refused reads the danger at the TP spot again this often (WaveWatch.RecheckTp;
-- #333, game 245 t=1162: Techies walked 10550 to our bottom T1 on one refused read). A choice.
Rules.TP_RECHECK = 3
-- The item_tpscroll rule casts a claim's TP only from farther than this (ability_item_usage_generic.lua, wave-claim).
Rules.TP_MIN_DIST = 3000
-- A claimer must arrive within the wave's eta plus this many seconds (#333, game 100: Death Prophet t=797 and Lina
-- t=916 were picked 12000+ away for a wave 3-8s from the tower, their TP on cooldown, and walked 40s while the tower
-- was hit). Past that the tower has taken the wave and the defend mode answers it. A choice, not game data.
Rules.ARRIVE_SLACK = 10
-- A wave already at the tower (#333, live note 2026-12-24, build e2219b5: "min 22 no one assigned to defend radiant top
-- t1?"). At t=1336 five creeps and no hero stood at our top T1 (26%): `wave-skip ... eta=0 why=nobody-in-time
-- fastest=wisp:16s:walk`, and the defend mode cuts a creep-only push (`cut-no-heroes`), so nobody came. For a wave at
-- the tower (eta at most AT_TOWER_ETA, or the tower lost HP since the last scan), a farming core or a free support
-- counts as in time up to TOWER_WAIT seconds away while the tower is above TOWER_LOW_HP of its HP (Rules.TowerWait).
-- TOWER_WAIT 30, from that game: waves reached the T1 at t=1294 and t=1325 (`wave-skip lane=top tier=1`), about 30s
-- apart, so a bot sent within 30s is near the tower when the next wave comes, even when the tower has killed this one
-- and the claim ended (why=cleared); the walkers left out at t=1325 and t=1336 needed 18s and
-- 16s; game 100's 40s walks (the reason for ARRIVE_SLACK) stay out. The HP read (0.40 at t=1324, 0.26 at t=1336,
-- 0.12 at t=1348: about 21 HP a second on the T1's 1800, GameValues.Tower[1].StatusHealth) gave the T1 about 22s at
-- t=1336, but it stood until t=1432: the tower killed the wave (creeps=1 at t=1348). That estimate is too short to
-- set the limit, so it is only logged (towerSecs=, Rules.TowerRate). Choices, not game data.
Rules.AT_TOWER_ETA = 1
Rules.TOWER_WAIT = 30
Rules.TOWER_LOW_HP = 0.1
-- Seconds of HP reads the tower's damage rate is taken over (Rules.TowerRate). A choice.
Rules.RATE_WINDOW = 5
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

-- The danger read before a TP claim (#333, game 120). WaveThreat counts only the enemies seen in the last 2s near a
-- wave under our tower (the tower cover), which is right for a walk from nearby but not for a lone TP from across the
-- map: Techies t=819 TP'd to our bottom T1 while four Dire stood in the fog and died at t=834; Dazzle t=1355 TP'd to
-- his top T2 and died at t=1381 to three (`danger=4 missing=2`). Checked at the pick and again at the TP cast. t = {
--   missing     enemy heroes unseen for 10s+ (DangerMap.Missing)
--   missingNear the missing ones that could reach the TP target (Rules.MissingNear); the fog rule counts these, and
--               all the missing when it is nil
--   riverSide   the TP's target is on or past the river (Rules.RiverSide)
--   danger      enemies that could reach the TP spot or the wave within 5s (DangerMap.Danger, the larger of the two)
--   strength    the bot's own side there: 1 (the bot) + allied heroes near the TP spot
--   strictness  DangerMap.Strictness (0: a difficulty that turns the danger map off)
-- }
-- Returns true, or false and "fog" (2+ missing near, target at the river) | "danger" (danger >= strength). Choices,
-- not game data. The wave watch (wave_watch.lua TpCheck) and the split defence (defend_split.lua TpRisk) both ask it.
Rules.FOG_MISSING = 2
function Rules.TpClaimCheck(t)
	if t == nil or (t.strictness or 1) <= 0 then
		return true, nil
	end
	local fog = t.missingNear
	if fog == nil then
		fog = t.missing or 0
	end
	if fog >= Rules.FOG_MISSING and t.riverSide then
		return false, "fog"
	end
	if (t.danger or 0) >= math.max(1, t.strength or 1) then
		return false, "danger"
	end
	return true, nil
end

-- The fog rule's count (#333, 2026-12-24 live, t=1870): Techies' TP to our bottom T1 was refused with `missing=4`, and
-- the split defence left the lane (`tp-fog:2`), while three of the four had last been seen in our top lane. A missing
-- enemy counts only when it could walk from its last-seen spot to the TP target in its time unseen + the TP channel
-- + FOG_MARGIN. One unseen FOG_ANYWHERE or longer always counts: it could be anywhere. (In that game the three were
-- unseen ~46s, so they still counted: see tests/test_wave_watch_rules.lua.)
Rules.FOG_UNSEEN = 10 -- unseen this long: missing (danger_map_rules.lua MISSING_AFTER; a test keeps the two equal)
-- Walk speed: base MovementSpeed 270-330 (npc_heroes.txt, as danger_map_rules.lua DEFAULT_SPEED) plus boots. A choice;
-- an enemy last seen moving faster (DangerMap keeps its latest speed) uses its own.
Rules.FOG_SPEED = 350
Rules.FOG_CHANNEL = 3 -- TP scroll channel: items.txt item_tpscroll "AbilityChannelTime" "3.0" (2026-12-11 game files)
Rules.FOG_MARGIN = 5 -- seconds after the landing: the walk to the wave and the fight's start (a choice)
-- Seconds unseen after which a missing enemy counts wherever it was seen. Maintainer (2026-12-24, after game 244):
-- "40s is too long, the hero could have changed lane". The walk reach does not cover a TP to another lane, so the
-- last-seen spot is trusted for 10-20 s only (20 is a choice). A never-seen enemy reads at its fountain, unseen since
-- the horn.
Rules.FOG_ANYWHERE = 20

-- How many missing enemies could reach one of `points` ({ x =, y = }: the TP spot, the wave). enemies: DangerMap's
-- snapshot entries { x =, y =, unseen =, speed = } (DangerMap.Enemies).
function Rules.MissingNear(enemies, points)
	local count = 0
	for _, e in ipairs(enemies or {}) do
		local unseen = e.unseen or 0
		if unseen >= Rules.FOG_UNSEEN then
			local near = unseen >= Rules.FOG_ANYWHERE
			if not near then
				local reach = math.max(e.speed or 0, Rules.FOG_SPEED) * (unseen + Rules.FOG_CHANNEL + Rules.FOG_MARGIN)
				for _, p in ipairs(points or {}) do
					local dx, dy = (e.x or 0) - p.x, (e.y or 0) - p.y
					if dx * dx + dy * dy <= reach * reach then
						near = true
						break
					end
				end
			end
			if near then
				count = count + 1
			end
		end
	end
	return count
end

-- The near count let a TP through that the whole missing count would refuse (TpClaimCheck's fog rule): for the
-- tp-fog-pass log line. Only when the check as a whole passes; t is TpClaimCheck's table.
function Rules.TpFogPass(t)
	if t == nil or (t.strictness or 1) <= 0 or t.missingNear == nil or not t.riverSide or not Rules.TpClaimCheck(t) then
		return false
	end
	return (t.missing or 0) >= Rules.FOG_MISSING and t.missingNear < Rules.FOG_MISSING
end

-- Is a claim's target on or past the river? Our T1s stand at the river's edge on every lane (the river runs between
-- the two teams' T1s), so a T1 wave comes up out of the river; a T2 stands a lane's length inside our half. farSide:
-- the wave is nearer an enemy tower than ours (DangerMap.FarSide).
function Rules.RiverSide(tier, farSide)
	return tier == 1 or farSide == true
end

-- The candidates that walk (how ~= "tp"): a refused TP leaves the wave to them.
-- walkTp (a wave at the tower, Rules.TowerWait): a TP candidate with walkSecs comes back as a walker (a copy with
-- how = "walk", secs = walkSecs), so a bot whose TP is refused may still walk in within the tower's wait.
function Rules.WalkersOnly(candidates, walkTp)
	local list = {}
	for _, c in ipairs(candidates or {}) do
		if c.how ~= "tp" then
			list[#list + 1] = c
		elseif walkTp and c.walkSecs ~= nil then
			local walker = {}
			for key, value in pairs(c) do
				walker[key] = value
			end
			walker.how, walker.secs = "walk", c.walkSecs
			walker.tpRefused = true -- WaveWatch.RecheckTp asks the TP again on the way
			list[#list + 1] = walker
		end
	end
	return list
end

-- A team push (#333, game 101): this many allied bots in the push group (a push mode, or raised into a group push)
-- make the team's push one the wave watch must not break up. The group keeps at least this many when one support
-- leaves it for a wave (the "push" pick). Choices, not game data.
Rules.PUSH_GROUP = 3
-- The farm desire of a bot that left a push group for a wave: above the push floors it beats (strength 0.78,
-- advantage window 0.8) after the push side yields (StrengthPush.LaneDesire), under a real retreat.
Rules.PUSH_SPARE_DESIRE = 0.85
-- The push desire a bot holding such a claim keeps (StrengthPush.LaneDesire), under the farm cap of a group push
-- (#87's yield-group-push: the push desire minus 0.1) and FARM_CAP 0.7.
Rules.PUSH_SPARE_YIELD = 0.3
-- A bot within this distance of 2+ bots of the push group stands with it (game 101 t=2000: Lina in farm mode at the
-- bottom push with Sniper and Dark Willow in push_tower_bot took a top T1 wave). A choice.
Rules.PUSH_NEAR = 1600

-- Is a bot at (x, y) with the push group? group: { { x =, y = }, ... } of the push group's bots.
function Rules.NearPushGroup(x, y, group)
	local n = 0
	for _, member in ipairs(group or {}) do
		local dx, dy = member.x - x, member.y - y
		if dx * dx + dy * dy <= Rules.PUSH_NEAR * Rules.PUSH_NEAR then
			n = n + 1
			if n >= 2 then
				return true
			end
		end
	end
	return false
end
-- A T1 above this HP share is left to its own wave while the push target is a T3 or deeper (#333, game 101).
Rules.PUSH_DEEP_T1_HP = 0.5

-- Who claims the wave. candidates: list of { core = bool, farming = bool (in farm mode), free = bool (no other job),
-- gather = bool (in a Roshan gather that can spare it, Rules.RoshanSpare), inPush = bool (in the team's push group),
-- secs = travel seconds }. The nearest farming core (pos 1-3), else the nearest free support, else the nearest bot
-- the Roshan gather can spare; a core that is not farming and a busy support are not picked. With eta, a bot that
-- cannot arrive within eta + Rules.ARRIVE_SLACK is not picked either (for a wave at the tower see towerWait below).
-- push = { active = bool, size = bots in the push group } (nil: no team push). During a team push no bot of the push
-- group is picked as a core, support or gather bot (#333, game 101: Lina t=965 left an advantage push for a top T1
-- wave; Death Prophet t=1128 left 3s before the strength push on the T4s). Only a support of the group may go, last,
-- while the group keeps Rules.PUSH_GROUP without it (game 101 t=773 and t=1755: our bottom T1 took creep-only waves
-- while 4-5 bots pushed elsewhere, `cut-push-group`).
-- Returns the index and "core" | "support" | "gather" | "push", or nil and "nobody" (no candidate had the role) |
-- "nobody-in-time" (some had, none arrives in time).
local PICK_TIERS = { "core", "support", "gather", "push" }

-- A base window (#333, game 103): an advantage, wipe or Aegis window whose push is at the enemy's T3 or deeper (a T3,
-- barracks, a T4 or the Ancient). Game 103: Dark Willow TP'd out of the dead3+Aegis window at the enemy T4 for a wave
-- at our mid T2 (t=2109, kind=push), and Earth Spirit held `push-yield why=wave-claim` at t=2330-2351 in the dead3
-- window. Each base window lost 1-3 of its 5 pushers. w = {
--   active      the team's push group has Rules.PUSH_GROUP bots
--   window      the window's name (nil: none)
--   pushTier    the enemy's outermost living tower tier on the push lane (4: none left)
--   baseTarget  the window's own target is a T4 or the Ancient (#87's Push.AdvantageWindow)
-- }
Rules.BASE_TIER = 3
function Rules.BaseWindow(w)
	if w == nil or not w.active or w.window == nil then
		return false
	end
	return w.baseTarget == true or (w.pushTier ~= nil and w.pushTier >= Rules.BASE_TIER)
end
-- Does a held claim end for a base window? c = { base = Rules.BaseWindow, kind = the claim's pick kind, inGroup = its
-- bot is in the push group now, towerTier = our tower the wave walks to }. A claim from the push group (kind=push, or a
-- bot that has joined the group since) ends. The only exception is a wave at our own T3 or T4 (the wave watch claims
-- only T1/T2 waves today, so it does not come up yet).
function Rules.BaseWindowDrops(c)
	if c == nil or not c.base or (c.towerTier or 1) >= Rules.BASE_TIER then
		return false
	end
	return c.kind == "push" or c.inGroup == true
end

local function InTier(tier, c, push)
	local pushing = push ~= nil and push.active
	if pushing and c.inPush and tier ~= "push" then
		return false
	end
	-- No support out of the push group in a base window (Rules.BaseWindow; push.base set by the caller).
	if tier == "push" and push ~= nil and push.base then
		return false
	end
	if tier == "core" then
		return c.core and c.farming
	elseif tier == "support" then
		return not c.core and c.free
	elseif tier == "gather" then
		return c.gather == true
	end
	return pushing and c.inPush == true and not c.core and (push.size or 0) - 1 >= Rules.PUSH_GROUP
end

-- The wider in-time limit for a wave at the tower (see Rules.TOWER_WAIT): eta at most Rules.AT_TOWER_ETA, or towerHit
-- (the tower lost HP since the last scan), with the tower's HP share above Rules.TOWER_LOW_HP. nil: the eta limit only.
function Rules.TowerWait(eta, towerHit, hpShare)
	if eta == nil or (hpShare or 0) <= Rules.TOWER_LOW_HP then
		return nil
	end
	if eta > Rules.AT_TOWER_ETA and towerHit ~= true then
		return nil
	end
	return math.max(eta + Rules.ARRIVE_SLACK, Rules.TOWER_WAIT)
end

-- The tower's HP lost per second over its last Rules.RATE_WINDOW seconds of reads, for the logs. samples: the lane's
-- list of { hp =, at = }, oldest first; this read is appended and reads older than the window are dropped. nil: no
-- earlier read.
function Rules.TowerRate(samples, hp, now)
	samples[#samples + 1] = { hp = hp, at = now }
	while #samples > 2 and now - samples[2].at >= Rules.RATE_WINDOW do
		table.remove(samples, 1)
	end
	local first = samples[1]
	if #samples < 2 or now <= first.at then
		return nil
	end
	return math.max(0, first.hp - hp) / (now - first.at)
end

-- In a base window (push.base) a support the "push" tier would have sent in time is not picked: nil, "base-window" and
-- its index come back when nobody else was picked.
-- towerWait (Rules.TowerWait; nil: none): when nobody of any tier arrives within eta + ARRIVE_SLACK, the nearest
-- farming core, else free support, that arrives within towerWait is picked. A bot of the Roshan gather or the push group
-- keeps the eta limit: it leaves its group only for a wave it reaches in time. A pick also returns why it was in time:
-- "eta" or "tower" (the 4th value).
function Rules.PickClaimer(candidates, eta, push, towerWait)
	local limit = eta ~= nil and eta + Rules.ARRIVE_SLACK or math.huge
	local late = false
	local blocked = nil
	local unblocked = push ~= nil and push.base and { active = push.active, size = push.size } or nil
	for _, tier in ipairs(PICK_TIERS) do
		local best, bestSecs = nil, math.huge
		for i, c in ipairs(candidates or {}) do
			if
				tier == "push"
				and unblocked ~= nil
				and blocked == nil
				and (c.secs or math.huge) <= limit
				and InTier(tier, c, unblocked)
			then
				blocked = i
			end
			if InTier(tier, c, push) then
				local secs = c.secs or math.huge
				if secs > limit then
					late = true
				elseif secs < bestSecs then
					best, bestSecs = i, secs
				end
			end
		end
		if best ~= nil then
			return best, tier, nil, "eta"
		end
	end
	if late and towerWait ~= nil and towerWait > limit then
		for _, tier in ipairs({ "core", "support" }) do
			local best, bestSecs = nil, math.huge
			for i, c in ipairs(candidates or {}) do
				local secs = c.secs or math.huge
				if secs <= towerWait and secs < bestSecs and InTier(tier, c, push) then
					best, bestSecs = i, secs
				end
			end
			if best ~= nil then
				return best, tier, nil, "tower"
			end
		end
	end
	if blocked ~= nil then
		return nil, "base-window", blocked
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
--   fitWithout  the Roshan take's group fit (RoshanRules.GroupFit, #87) of the others without this bot: false = it
--               fails, so nobody leaves (game 101 t=1596: Earth Spirit left, and at t=1613 the four left logged
--               `drop why=commit-fit tank-short(tank=20,half=32,...,n=4)` and the team held 20s). nil: no fit model
--               in this build, the count above decides.
function Rules.RoshanSpare(g)
	if g.hit or g.atPit or g.fitWithout == false then
		return false
	end
	local min = g.min or 4
	if (g.grouped or 0) >= min then
		return false
	end
	return (g.inRoshan or 0) - 1 >= min
end

-- Leave a T1 wave to the tower while the team pushes deep (#333, game 101): a T1 over Rules.PUSH_DEEP_T1_HP while the
-- push target is a T3 or deeper. tier: our tower's tier (1-2); towerHp: its HP share; pushTier: the push target's
-- tier (nil: no team push).
function Rules.PushDeepSkip(tier, towerHp, pushTier)
	return tier == 1 and pushTier ~= nil and pushTier >= 3 and (towerHp or 0) > Rules.PUSH_DEEP_T1_HP
end

-- The travel limit of a claim: the claimer's travel seconds (Rules.Travel) plus Rules.TRAVEL_SLACK.
function Rules.TravelLimit(secs)
	return (secs or 0) + Rules.TRAVEL_SLACK
end

-- A support out of the team's push group (kind=push) is pulled only for a wave that hurts the tower now (#333, game
-- 102): the tower was hit by creeps in the last scan (towerHit), or the wave reaches its range within PUSH_PICK_ETA
-- seconds. Of game 102's eight push picks, the one at eta=0 (Spirit Breaker t=1084, top T2) saw the tower lose 661
-- HP; the seven at eta 3-12 saw it lose nothing, and in the three that timed out (t=929, 1173, 1355) the tower lost
-- nothing in 40s with the wave not cleared, so the wave never reached it (the eta assumes it walks on; our next wave
-- meets it first, likely, not traced). It applies to the
-- claimed tower, T1 or T2. A choice, not game data.
Rules.PUSH_PICK_ETA = 2
function Rules.PushPickWorth(eta, towerHit)
	return towerHit == true or (eta or math.huge) <= Rules.PUSH_PICK_ETA
end

-- Why a claim ends now (nil: it goes on). s = {
--   age        seconds since it was made
--   arrivedFor seconds since the claimer first got within Rules.AT_WAVE of the wave (nil: not yet)
--   travelLimit  seconds it has to get there (Rules.TravelLimit; nil: CLAIM_MAX)
--   acked      the claimer took it in its farm desire
--   alive      the claimer is alive
--   onJob      the claimer is in farm mode or defends this lane
--   busyFor    seconds the claimer has not been on the job
--   atWave     the claimer's distance to the wave
--   creepsLeft enemy lane creeps still at the wave (visible ones: the unit list holds no creep in the fog)
--   visible    the wave's spot is in our vision (none left there means gone, not only unseen)
--   towerAlive the tower the wave walks to still stands
--   seen       enemy heroes seen at the wave
--   fountain   the claim a fountain TP made (kind=fountain, WaveWatch.FountainTower): an enemy group at the wave
--              (fountainSeen >= FOUNTAIN_GROUP) ends it there too, and it lasts FOUNTAIN_MAX at the wave, not CLAIM_MAX
--   fountainSeen  enemy heroes last seen near the wave, each once (seen also counts the danger read)
-- }
-- Reasons: cleared | tower-lost | dead | no-ack | busy | heroes | late | timeout.
-- FOUNTAIN_GROUP and FOUNTAIN_MAX are choices, not game data (#333, game 257: the bot back from the fountain is alone
-- at the wave, and a team fight elsewhere may need him once the creeps are dealt with).
Rules.FOUNTAIN_GROUP = 2
Rules.FOUNTAIN_MAX = 25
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
	if s.fountain and (s.fountainSeen or 0) >= Rules.FOUNTAIN_GROUP then
		return "heroes"
	end
	if not s.onJob and (s.atWave or math.huge) > Rules.AT_WAVE and (s.busyFor or 0) >= Rules.BUSY_SECONDS then
		return "busy"
	end
	if s.arrivedFor ~= nil then
		if s.arrivedFor >= (s.fountain and Rules.FOUNTAIN_MAX or Rules.CLAIM_MAX) then
			return "timeout"
		end
	elseif (s.age or 0) >= (s.travelLimit or Rules.CLAIM_MAX) then
		return "late"
	end
	return nil
end

-- Does the bot farm an outer lane wave instead of its camp (Rules.PreferBaseWave did not apply)? l = {
--   creeps     enemy lane creeps seen at the lane front
--   allyOn     another allied hero is at that front
--   waveDist   bot to the lane front
--   campDist   bot to its camp (nil: no camp)
--   finishing  the bot is finishing a camp (its creeps are next to it)
--   slack      how much farther than the camp the wave may be (nil: LANE_SLACK; #116 shrinks it while Madstone is needed)
-- }
function Rules.PreferLaneOverCamp(l)
	if (l.creeps or 0) < 2 or l.allyOn or l.finishing then
		return false
	end
	local waveDist = l.waveDist or math.huge
	if waveDist <= Rules.LANE_NEAR then
		return true
	end
	return l.campDist == nil or waveDist <= l.campDist + (l.slack or Rules.LANE_SLACK)
end

-- Every role farms lane waves after the laning stage (#333, 2026-12-24 decision: supports too); before it, a core.
function Rules.LaneRoleOk(core, laning)
	return core == true or not laning
end

-- Does the team's note on a lane wave keep `me` off it (WaveWatch.LaneFarmBy)? note and me = {
--   name     the bot
--   dist     its distance to the wave (nil: not known, the farthest)
--   farming  its active mode is farm. Farm's desire picks a wave in every mode, so a pick from another mode only holds
--            against bots that don't farm either: a pushing bot never keeps a farming one off a wave
--   claim    it holds the wave watch's claim there: nothing takes that note
--   at       note only: when it was last written; since: when this bot took the wave
-- }
-- #333, game 245 t=2292 and t=2381: Puck and Primal Beast, both in the top push, printed the same pick in one second.
function Rules.LaneNoteHolds(note, me, now)
	if note == nil or note.name == me.name or now - (note.at or -999) > Rules.LANE_GOING then
		return false
	end
	if note.claim then
		return true
	end
	if me.claim then
		return false
	end
	if (note.farming == true) ~= (me.farming == true) then
		return note.farming == true
	end
	if now - (note.since or -999) <= Rules.LANE_CONTEST then
		return (note.dist or math.huge) <= (me.dist or math.huge)
	end
	return true
end

-- Is it time to ask a claim's refused TP again (WaveWatch.RecheckTp)? Only a claim that walks because its TP was refused
-- (Rules.WalkersOnly) and is not at the wave yet, every TP_RECHECK seconds.
function Rules.TpRecheckDue(claim, now)
	return claim.how == "walk"
		and claim.tpRefused == true
		and claim.arrivedAt == nil
		and now >= (claim.tpRecheckAt or (claim.at or now) + Rules.TP_RECHECK)
end

-- Does a claim keep its bot on the walk: no lane creeps, camp or rune on the way (#333, game 245 t=1162-1186)? A claim
-- for a wave at the tower (inTime=tower) that its bot took, until the bot first gets within AT_WAVE of the wave.
function Rules.ClaimWalks(claim)
	return claim ~= nil and claim.inTime == "tower" and claim.acked == true and claim.arrivedAt == nil
end

-- Extra slack and reach for a lane wave at depth, its distance to our Ancient. It is 0 at BASE_FAR or more, BASE_BONUS
-- at BASE_NEAR or less, and linear in between. A nil depth gets 0.
function Rules.BaseBonus(depth)
	if depth == nil then
		return 0
	end
	local frac = (Rules.BASE_FAR - depth) / (Rules.BASE_FAR - Rules.BASE_NEAR)
	return Rules.BASE_BONUS * math.max(0, math.min(1, frac))
end

-- How far from the bot a lane front may be and still be a farm candidate. depth is nil when there is no real wave
-- there; then the reach is LANE_REACH.
function Rules.LaneReach(depth)
	return Rules.LANE_REACH + Rules.BaseBonus(depth)
end

-- Is a lane wave deep? It is when it is in a living tower's range (atTower: it hits the tower), or nearer our Ancient
-- than our T2 on its lane. t2Depth is the T2's distance to our Ancient; for a T2 the scan never saw, BASE_NEAR is used.
-- Returns true and "tower" or "t2", or false.
function Rules.WaveDeep(depth, t2Depth, atTower)
	if atTower then
		return true, "tower"
	end
	if depth ~= nil and depth < (t2Depth or Rules.BASE_NEAR) then
		return true, "t2"
	end
	return false, nil
end

-- The slack a lane wave has over the bot's camp: LANE_SLACK plus the wave's BaseBonus. shrink (0-1, nil: none) is the
-- factor the bot's Madstone need puts on it (#116, PR #557: MadstoneRules.LaneSlack). The 2026-12-24 decision keeps the
-- shrink off a deep wave (past our T2, or hitting a tower).
function Rules.BaseSlack(depth, deep, shrink)
	local slack = Rules.LANE_SLACK + Rules.BaseBonus(depth)
	if not deep and shrink ~= nil then
		slack = slack * math.max(0, math.min(1, shrink))
	end
	return slack
end

-- Does the base-wave rule decide this wave? Only with a known depth, and with a bonus or a deep wave (one hitting a tower
-- with no bonus still skips the Madstone shrink). An outer wave goes to Rules.PreferLaneOverCamp.
function Rules.BaseApplies(depth, deep)
	return depth ~= nil and (deep == true or Rules.BaseBonus(depth) > 0)
end

-- Is a wave dist away in reach of a bot whose camp is campDist away (nil: no camp), with that slack?
function Rules.WaveInReach(dist, campDist, slack)
	local d = dist or math.huge
	return d <= Rules.LANE_NEAR or campDist == nil or d <= campDist + (slack or Rules.LANE_SLACK)
end

-- Does the bot farm a lane wave near our base instead of its camp (#333, 2026-12-24 decision)? b has the fields of
-- Rules.PreferLaneOverCamp, plus:
--   depth   the wave's distance to our Ancient (nil: not known)
--   deep    Rules.WaveDeep
--   shrink  the Madstone factor (Rules.BaseSlack)
-- Returns nil when the rule does not apply (Rules.BaseApplies); then the plain rule decides. Otherwise it returns the
-- answer and the slack it used.
function Rules.PreferBaseWave(b)
	if not Rules.BaseApplies(b.depth, b.deep) then
		return nil
	end
	local slack = Rules.BaseSlack(b.depth, b.deep, b.shrink)
	if (b.creeps or 0) < 2 or b.allyOn or b.finishing then
		return false, slack
	end
	return Rules.WaveInReach(b.waveDist, b.campDist, slack), slack
end

-- Where a bot that leaves the fountain by TP lands instead of its own lane (#333; live game c8b4b8f, 17:34, the
-- maintainer: "min 18 dire won't defend bottom lane"): one of our outer towers that creeps alone are hitting. Chaos
-- Knight came back to life and teleported to a camp at the top while three or four creeps took the bottom T1 from 81%
-- to 58%, and nobody else could get there. In games 246-253, 14 of 154 such TPs after 12:00 went past a tower like that.
-- t = { hitAgo (seconds since the tower last lost health, nil: not lately), creeps, own (theirs and ours at the tower),
-- taken (another bot has the claim or the split send), allies (our heroes near it), seen (enemy heroes near it), tpOk
-- (Rules.TpClaimCheck), towerHp (share) }. Returns why not: "no-hit" | "held" | "taken" | "ally" | "enemy" | "danger",
-- or nil. FOUNTAIN_HIT and FOUNTAIN_CREEPS are choices.
Rules.FOUNTAIN_HIT = 5
Rules.FOUNTAIN_CREEPS = 2
function Rules.FountainTowerWhy(t)
	if t.hitAgo == nil or t.hitAgo > Rules.FOUNTAIN_HIT or (t.creeps or 0) < Rules.FOUNTAIN_CREEPS then
		return "no-hit"
	end
	if (t.own or 0) >= t.creeps then
		return "held"
	end
	if t.taken then
		return "taken"
	end
	if (t.allies or 0) > 0 then
		return "ally"
	end
	if (t.seen or 0) > 0 then
		return "enemy"
	end
	if not t.tpOk then
		return "danger"
	end
	return nil
end
-- The index of the tower to land at (the lowest health first), or nil.
function Rules.FountainTower(towers)
	local best = nil
	for index, t in ipairs(towers) do
		if Rules.FountainTowerWhy(t) == nil and (best == nil or (t.towerHp or 1) < (towers[best].towerHp or 1)) then
			best = index
		end
	end
	return best
end

-- Which lane wave the bot farms (#333, 2026-12-24 decision): the one nearest our base, not the one nearest the bot.
-- waves holds { lane, dist (bot to the wave), depth, inReach }. held is the lane the flip guard keeps (Rules.LANE_HOLD),
-- or nil. The wave nearest the bot keeps the pick unless the deepest wave is DEPTH_MARGIN or more nearer our Ancient.
-- Returns the lane (nil: no wave in reach), the in-reach wave nearest the bot, and why: held, nearest or nearest-base.
function Rules.PickBaseWave(waves, held)
	local nearest, deepest, keep = nil, nil, nil
	for _, w in ipairs(waves or {}) do
		if w.inReach then
			if nearest == nil or (w.dist or math.huge) < (nearest.dist or math.huge) then
				nearest = w
			end
			if deepest == nil or (w.depth or math.huge) < (deepest.depth or math.huge) then
				deepest = w
			end
			if held ~= nil and w.lane == held then
				keep = w
			end
		end
	end
	if nearest == nil then
		return nil, nil, nil
	end
	if keep ~= nil then
		return keep.lane, nearest.lane, "held"
	end
	if
		deepest ~= nearest
		and deepest.depth ~= nil
		and (nearest.depth or math.huge) - deepest.depth >= Rules.DEPTH_MARGIN
	then
		return deepest.lane, nearest.lane, "nearest-base"
	end
	return nearest.lane, nearest.lane, "nearest"
end

return Rules
