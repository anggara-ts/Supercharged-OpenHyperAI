-- The bot API side of push_dive_rules.lua (#12, #333; game 314 live notes, maintainer decisions of 2026-12-29). The
-- rules, their numbers and the game 314 evidence are in that file's header.
--
-- Hooks (no new top-level local in the root scripts: the push mode files require this module inline):
--   PushDive.DiveDesire(bot, lane, desire)  mode_push_tower_*_generic.lua GetDesire, after StrengthPush.LaneDesire (so
--                                           the strength floor and the group-join are capped too).
--   PushDive.ChaseThink(bot, lane)          mode_push_tower_*_generic.lua Think, before Push.PushThink; true: it acted.
--   PushDive.HurtSkip(bot, lane, desire)    strength_push.lua Joins: a hurt bot is no strength joiner of such a dive.
--   bot._pushChase                          Fu.IsGoingOnSomeone (bot_mode.lua): the hero's own chase spells run while
--                                           the chase does (the push mode is not a "going on someone" mode).
--
-- Lines:
--   [SHy-PUSH] t= <team> dive-give-up lane= tower= tier= by= dist= reach= creeps= alive=/ unaccounted= seenNear= away=
--     hp= hold=
--     strength=ended|-        once per give-up (the team's push on that lane stays at PushDiveRules.PUSH_CAP for hold s)
--   [SHy-PUSH] t= <hero> dive-yield why=give-up|hurt lane= tower= desire=<was>-><now> hp= left=
--     once per give-up per bot (why=give-up), every 5 s per bot (why=hurt)
--   [SHy-PUSH] t= <hero> dive-fog-read lane= tower= dist= reach= creeps= alive=/ unaccounted= seenNear= away=
--     fog=yes|no why=
--     at most every 10 s per bot, only inside the dive distance while no give-up runs (how often the fog read said no)
--   [SHy-PUSH] t= <hero> chase-start target= lane= dist= hp= targetHp= toKill= toDie= allies= est= atk= unaccounted=
--   [SHy-PUSH] t= <hero> chase-end result=kill|leave|lost why= target= lasted= dist= hp= targetHp= toKill= toDie=
--     (why=unaccounted|give-up: the chase gate closed while it ran; why=mode: another mode took the bot, read in the
--     push GetDesire every 0.25 s, so the chase does not stay "running" while the bot defends or retreats)
--   [SHy-PUSH] t= <hero> chase-skip why=slow|loses|others|tower target= dist= hp= targetHp= toKill= toDie=
--     at most every 10 s per bot, for a hurt hero in range the chase did not take
--   [SHy-PUSH] t= <hero> chase-skip why=unaccounted|give-up unaccounted= giveUp= target= lane= dist= hp= targetHp=
--     the chase gate (3+ enemies unaccounted for, or the team's give-up on the lane): when its answer changes per bot,
--     else every 10 s at most, for a hurt hero in range
--
-- Cost (no new per-frame scan):
--   DiveDesire: a table read per push desire call; a bot whose desire is above the cap reads its lane's tower and the
--     fog at most every 0.5 s per lane (the enemy last-seen table once a second per team: 5 GetHeroLastSeenInfo; the
--     lane's tower once a second per team and lane; our lane creeps only inside the dive distance).
--   ChaseThink: a start scan at most every 0.5 s per bot in a push mode (one GetNearbyHeroes); the damage estimates
--     only for a hurt lone hero in range; a running chase re-reads every 0.25 s. The chase gate reads the team's fog
--     table (no new engine call) once per scan with a hurt hero in range, and at each 0.25 s re-read of a chase.
--   The mode watch (DiveDesire, every push GetDesire): a table read; while a chase runs, GetActiveMode and
--     GetHeroDeaths once per 0.25 s per bot.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local Rules = require(GetScriptDirectory() .. "/lib/systems/push_dive_rules")
local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")

local PushDive = {}
PushDive.Rules = Rules

local Tower = Dota.Tower
local LANE_TOWERS = {
	[LANE_TOP or 1] = { Tower.Top1, Tower.Top2, Tower.Top3 },
	[LANE_MID or 2] = { Tower.Mid1, Tower.Mid2, Tower.Mid3 },
	[LANE_BOT or 3] = { Tower.Bot1, Tower.Bot2, Tower.Bot3 },
}
local READ_EVERY = 0.5
local FOG_EVERY = 1
local TOWER_EVERY = 1
local CHASE_SCAN_EVERY = 0.5
local CHASE_READ_EVERY = 0.25
local ALLY_RADIUS = 1200

local teams = {}
local function TeamState(team)
	local state = teams[team]
	if state == nil then
		state = { giveUp = {}, towers = {}, fog = nil }
		teams[team] = state
	end
	return state
end

local function TeamName(team)
	return team == TEAM_DIRE and "dire" or "radiant"
end

local function Short(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	if not ok or type(name) ~= "string" then
		return "-"
	end
	name = string.gsub(name, "npc_dota_hero_", "")
	name = string.gsub(name, "npc_dota_", "")
	return name
end

local function Dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- The first standing enemy tower (tier 1-3) on the lane: { unit, loc, tier, range, name }, or nil. Once a second per
-- team and lane.
function PushDive.LaneTower(team, lane, now)
	local state = TeamState(team)
	local cached = state.towers[lane]
	if cached ~= nil and now - cached.at < TOWER_EVERY and now >= cached.at then
		return cached.info
	end
	local info = nil
	local enemy = GetOpposingTeam()
	for tier, id in ipairs(LANE_TOWERS[lane] or {}) do
		local tower = GetTower(enemy, id)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local values = GameValues.Tower[tier]
			info = {
				unit = tower,
				loc = tower:GetLocation(),
				tier = tier,
				-- scripts/npc/npc_units.txt AttackRange (700 for every tier).
				range = values ~= nil and values.AttackRange or 700,
				name = Short(tower),
			}
			break
		end
	end
	state.towers[lane] = { at = now, info = info }
	return info
end

-- The enemy heroes: { total =, alive =, list = { { name =, alive =, ago =, loc = } } }, once a second per team.
function PushDive.Fog(team, now)
	local state = TeamState(team)
	local fog = state.fog
	if fog ~= nil and now - fog.at < FOG_EVERY and now >= fog.at then
		return fog
	end
	fog = { at = now, total = 0, alive = 0, list = {} }
	local okPlayers, players = pcall(GetTeamPlayers, GetOpposingTeam())
	for _, pid in ipairs(okPlayers and players or {}) do
		fog.total = fog.total + 1
		local okAlive, alive = pcall(IsHeroAlive, pid)
		alive = okAlive and alive == true
		local entry = { alive = alive }
		local okName, name = pcall(GetSelectedHeroName, pid)
		entry.name = okName and name or nil
		if alive then
			fog.alive = fog.alive + 1
			local okSeen, info = pcall(GetHeroLastSeenInfo, pid)
			local last = okSeen and type(info) == "table" and info[1] or nil
			if last ~= nil and last.location ~= nil then
				entry.ago, entry.loc = last.time_since_seen, last.location
			end
		end
		fog.list[#fog.list + 1] = entry
	end
	state.fog = fog
	return fog
end

-- The fog read at a spot: fogFive, why, the read { alive =, total =, unaccounted =, seenNear =, away = }.
function PushDive.FogAt(team, loc, now)
	local fog = PushDive.Fog(team, now)
	local seen = {}
	for _, entry in ipairs(fog.list) do
		if entry.alive then
			seen[#seen + 1] = { ago = entry.ago, dist = entry.loc ~= nil and Dist(entry.loc, loc) or nil }
		end
	end
	local seenNear, away, unaccounted = Rules.FogCounts(seen)
	local read = { alive = fog.alive, total = fog.total, unaccounted = unaccounted, seenNear = seenNear, away = away }
	local fogFive, why = Rules.FogFive(read)
	return fogFive, why, read
end

-- Enemy heroes other than the one named seen within radius of loc in the last FOG_SEEN_SECONDS (the fog table).
local function OthersNear(team, loc, radius, exceptName, now)
	local count = 0
	for _, entry in ipairs(PushDive.Fog(team, now).list) do
		if
			entry.alive
			and entry.name ~= exceptName
			and entry.ago ~= nil
			and entry.ago <= Rules.FOG_SEEN_SECONDS
			and entry.loc ~= nil
			and Dist(entry.loc, loc) <= radius
		then
			count = count + 1
		end
	end
	return count
end

-- The chase gate's read (Rules.ChaseGate): living enemies not seen anywhere in the last FOG_ACCOUNTED_SECONDS (the
-- dive give-up's count, from the same fog table) and the team's give-up on the lane. No engine call past the fog read.
local function GateRead(team, lane, now)
	local seen = {}
	for _, entry in ipairs(PushDive.Fog(team, now).list) do
		if entry.alive then
			seen[#seen + 1] = { ago = entry.ago }
		end
	end
	local _, _, unaccounted = Rules.FogCounts(seen)
	local giveUp = TeamState(team).giveUp[lane]
	local gate = { unaccounted = unaccounted, giveUp = giveUp ~= nil and now < giveUp.untilAt }
	gate.open, gate.why = Rules.ChaseGate(gate)
	return gate
end

local function Finishing(bot, now)
	return now - (bot._finishHoldActiveAt or -999) <= 1
end

-- A human's push order on this lane (#222): never capped here. Read only where a cap or a chase would apply, at most
-- every READ_EVERY per bot.
local ORDER_LANE = { top = LANE_TOP or 1, mid = LANE_MID or 2, bot = LANE_BOT or 3 }
local function Ordered(bot, lane)
	local now = DotaTime()
	local cached = bot._pushDiveOrder
	if cached == nil or now - cached.at >= READ_EVERY or now < cached.at then
		local ok, order = pcall(function()
			return require(GetScriptDirectory() .. "/lib/systems/human_orders").ForBot(bot)
		end)
		local pushLane = nil
		if ok and order ~= nil and order.kind == "push" then
			pushLane = ORDER_LANE[order.lane]
		end
		cached = { at = now, lane = pushLane }
		bot._pushDiveOrder = cached
	end
	return cached.lane ~= nil and cached.lane == lane
end

local function OurCreepsAt(bot, towerInfo)
	local count = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if
			creep ~= nil
			and not creep:IsNull()
			and creep:IsAlive()
			and GetUnitToLocationDistance(creep, towerInfo.loc) <= towerInfo.range + 100
		then
			count = count + 1
		end
	end
	return count
end

-- The per-bot read of a lane: { at, tower, dist, fogFive, fogWhy, fog, dive, diveWhy, creeps }, every READ_EVERY s.
local function LaneRead(bot, lane, now)
	bot._pushDiveRead = bot._pushDiveRead or {}
	local read = bot._pushDiveRead[lane]
	if read ~= nil and now - read.at < READ_EVERY and now >= read.at then
		return read
	end
	read = { at = now }
	bot._pushDiveRead[lane] = read
	local team = GetTeam()
	local towerInfo = PushDive.LaneTower(team, lane, now)
	if towerInfo == nil then
		return read
	end
	read.tower = towerInfo
	read.dist = GetUnitToLocationDistance(bot, towerInfo.loc)
	read.fogFive, read.fogWhy, read.fog = PushDive.FogAt(team, towerInfo.loc, now)
	if read.dist <= towerInfo.range + Rules.DIVE_MARGIN then
		read.creeps = OurCreepsAt(bot, towerInfo)
	end
	read.dive, read.diveWhy = Rules.Dive({
		dist = read.dist,
		range = towerInfo.range,
		creeps = read.creeps or 0,
		finishing = Finishing(bot, now),
	})
	return read
end

local function LogFogRead(bot, lane, read, now)
	if now < (bot._pushDiveFogLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._pushDiveFogLogAt = now + 10
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s dive-fog-read lane=%d tower=%s dist=%d reach=%d creeps=%d alive=%d/%d unaccounted=%d seenNear=%d away=%d fog=%s why=%s",
			now,
			Short(bot),
			lane,
			read.tower.name,
			math.floor(read.dist),
			math.floor(read.tower.range + Rules.DIVE_MARGIN),
			read.creeps or 0,
			read.fog.alive,
			read.fog.total,
			read.fog.unaccounted or 0,
			read.fog.seenNear,
			read.fog.away,
			read.fogFive and "yes" or "no",
			tostring(read.fogFive and read.diveWhy or read.fogWhy)
		)
	)
end

local function LogYield(bot, lane, why, towerName, was, now, left)
	local key = why == "give-up" and "_pushDiveYieldAt" or "_pushDiveHurtLogAt"
	if why == "give-up" then
		if bot[key] == left.startedAt then
			return
		end
		bot[key] = left.startedAt
	else
		if now < (bot[key] or -999) then
			return
		end
		bot[key] = now + 5
	end
	if Fu.IsMeepoClone(bot) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s dive-yield why=%s lane=%d tower=%s desire=%.2f->%.2f hp=%.2f left=%.0f",
			now,
			Short(bot),
			why,
			lane,
			tostring(towerName or "-"),
			was,
			Rules.Cap(was),
			Fu.GetHP(bot),
			left.untilAt ~= nil and (left.untilAt - now) or 0
		)
	)
end

-- A strength window on this lane ends with the give-up (strength_push.lua StrengthPush.EndFor). Returns "ended" or "-".
local function EndStrength(team, lane, now)
	local ok, ended = pcall(function()
		local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
		return StrengthPush.EndFor(team, lane, "fog-dive", now)
	end)
	return ok and ended and "ended" or "-"
end

local function GiveUp(bot, lane, read, now)
	local team = GetTeam()
	local state = TeamState(team)
	local giveUp = { startedAt = now, untilAt = now + Rules.GIVE_UP_SECONDS, tower = read.tower.name }
	state.giveUp[lane] = giveUp
	local strength = EndStrength(team, lane, now)
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s dive-give-up lane=%d tower=%s tier=%d by=%s dist=%d reach=%d creeps=%d alive=%d/%d unaccounted=%d seenNear=%d away=%d hp=%.2f hold=%d strength=%s",
			now,
			TeamName(team),
			lane,
			read.tower.name,
			read.tower.tier,
			Short(bot),
			math.floor(read.dist),
			math.floor(read.tower.range + Rules.DIVE_MARGIN),
			read.creeps or 0,
			read.fog.alive,
			read.fog.total,
			read.fog.unaccounted or 0,
			read.fog.seenNear,
			read.fog.away,
			Fu.GetHP(bot),
			Rules.GIVE_UP_SECONDS,
			strength
		)
	)
	return giveUp
end

-- The push desire of a lane after the dive rules: capped at PUSH_CAP during the team's give-up on the lane, for a hurt
-- bot (HurtSkip), and when this bot's dive arms a give-up. A finish hold and a human's push order are not capped.
local function DiveDesireRaw(bot, lane, desire)
	if type(desire) ~= "number" or desire <= Rules.PUSH_CAP then
		return desire
	end
	local now = DotaTime()
	if now < 0 or not bot:IsAlive() or bot:IsIllusion() then
		return desire
	end
	local state = TeamState(GetTeam())
	local giveUp = state.giveUp[lane]
	if giveUp ~= nil and now < giveUp.untilAt then
		if Finishing(bot, now) or Ordered(bot, lane) then
			return desire
		end
		LogYield(bot, lane, "give-up", giveUp.tower, desire, now, giveUp)
		return Rules.Cap(desire)
	end
	local read = LaneRead(bot, lane, now)
	if read.tower == nil then
		return desire
	end
	if Rules.HurtSkip(Fu.GetHP(bot), desire, read.fogFive) and not Finishing(bot, now) then
		if Ordered(bot, lane) then
			return desire
		end
		LogYield(bot, lane, "hurt", read.tower.name, desire, now, { untilAt = now })
		return Rules.Cap(desire)
	end
	if read.dist > read.tower.range + Rules.DIVE_MARGIN then
		return desire
	end
	if read.fogFive and read.dive then
		if Ordered(bot, lane) then
			return desire
		end
		giveUp = GiveUp(bot, lane, read, now)
		LogYield(bot, lane, "give-up", giveUp.tower, desire, now, giveUp)
		return Rules.Cap(desire)
	end
	LogFogRead(bot, lane, read, now)
	return desire
end

-- strength_push.lua Joins: a hurt bot does not join a strength window whose lane tower reads FogFive (the floor is a
-- real push, so desire = the floor).
local function HurtSkipRaw(bot, lane, desire)
	local now = DotaTime()
	if Fu.GetHP(bot) >= Rules.HURT_HP then
		return false
	end
	local read = LaneRead(bot, lane, now)
	if read.tower == nil or not Rules.HurtSkip(Fu.GetHP(bot), desire, read.fogFive) or Ordered(bot, lane) then
		return false
	end
	-- The strength join's skip prints the same line as the desire cap (dive-yield why=hurt, every 5 s per bot).
	LogYield(bot, lane, "hurt", read.tower.name, desire, now, { untilAt = now })
	return true
end

-- The bot's death count (a chase it died in ends result=lost); nil when the read fails.
local function Deaths(bot)
	local ok, n = pcall(GetHeroDeaths, bot:GetPlayerID())
	return ok and type(n) == "number" and n or nil
end

local function EndChase(bot, run, result, why, now, r)
	bot._pushChase = nil
	bot._pushChaseCooldownUntil = now + Rules.CHASE_COOLDOWN
	if Fu.IsMeepoClone(bot) then
		return
	end
	local target = run.target
	local targetHp = -1
	if target ~= nil and not target:IsNull() and target:IsAlive() then
		targetHp = Fu.GetHP(target)
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s chase-end result=%s why=%s target=%s lane=%d lasted=%.1f dist=%d hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f",
			now,
			Short(bot),
			result,
			why,
			run.name,
			run.lane,
			now - run.startedAt,
			r ~= nil and math.floor(r.dist or -1) or -1,
			Fu.GetHP(bot),
			targetHp,
			r ~= nil and r.toKill or -1,
			r ~= nil and r.toDie or -1
		)
	)
end

-- An error in the two desire hooks leaves the desire as it was (one [SHy-ERROR] line per bot).
local function LogError(bot, what, err)
	if not bot._pushDiveErr then
		bot._pushDiveErr = true
		print(string.format("[SHy-ERROR] t=%.0f %s push-dive %s: %s", DotaTime(), Short(bot), what, tostring(err)))
	end
end

-- The mode watch: push GetDesire runs every frame whatever mode won, so a chase whose bot another mode took ends
-- here, within CHASE_READ_EVERY (result=leave why=mode), not when the push mode comes back. A chaser that died ends lost
-- (GetDesire is skipped while dead; seen at the first read after the respawn).
local function WatchChase(bot, run, lane, now)
	if run.lane ~= lane or now < (run.modeReadAt or -999) then
		return
	end
	run.modeReadAt = now + CHASE_READ_EVERY
	local deaths = Deaths(bot)
	if deaths ~= nil and run.deaths ~= nil and deaths > run.deaths then
		EndChase(bot, run, "lost", "died", now, nil)
	elseif not Rules.ChaseModeKept(bot:GetActiveMode(), lane) then
		EndChase(bot, run, "leave", "mode", now, nil)
	end
end

function PushDive.DiveDesire(bot, lane, desire)
	local run = bot._pushChase
	if run ~= nil then
		local okWatch, err = pcall(WatchChase, bot, run, lane, DotaTime())
		if not okWatch then
			bot._pushChase = nil
			LogError(bot, "chase-watch", err)
		end
	end
	if type(desire) ~= "number" or desire <= Rules.PUSH_CAP then
		return desire
	end
	local ok, result = pcall(DiveDesireRaw, bot, lane, desire)
	if ok then
		return result
	end
	LogError(bot, "desire", result)
	return desire
end

function PushDive.HurtSkip(bot, lane, desire)
	local ok, result = pcall(HurtSkipRaw, bot, lane, desire)
	if ok then
		return result == true
	end
	LogError(bot, "hurt-skip", result)
	return false
end

-- The chase read of one target: { toKill, toDie, dist, others, covered, est, atk, allies }.
local function ChaseRead(bot, target, now)
	local DuelRules = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	local botLoc, targetLoc = bot:GetLocation(), target:GetLocation()
	local r = { dist = GetUnitToUnitDistance(bot, target) }
	r.others = OthersNear(GetTeam(), targetLoc, Rules.CHASE_LONE_RADIUS, target:GetUnitName(), now)
	-- Visible enemies near him too (the fog table is a second old at most).
	for _, enemy in ipairs(Fu.GetEnemiesNearLoc(targetLoc, Rules.CHASE_LONE_RADIUS) or {}) do
		if enemy ~= target and Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			r.others = math.max(r.others, 1)
		end
	end
	local okTowers, towers = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/push").EnemyTowersSeen()
	end)
	r.covered = okTowers and PushRules.CoveringTower(towers, botLoc.x, botLoc.y, targetLoc.x, targetLoc.y) ~= nil
	r.towerHit = bot:WasRecentlyDamagedByTower(1.0) == true
	-- The rules refuse these before they read the kill times: no estimates for them.
	if r.others > 0 or r.covered or r.towerHit then
		return r
	end
	-- Our heroes within ALLY_RADIUS of this bot (it counted): their 3 s estimates on him and their attack damage per
	-- second (DuelRules.ToKill counts the spells once, then the attacks), the same read as push.lua's HeroCoveredByTower
	-- and the duel read.
	local estimate, attackDps, allies, attackKnown = 0, 0, 0, true
	for _, ally in ipairs(Fu.GetAlliesNearLoc(botLoc, ALLY_RADIUS) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			allies = allies + 1
			local okEst, est = pcall(function()
				return ally:GetEstimatedDamageToTarget(true, target, DuelRules.ESTIMATE_SECONDS, DAMAGE_TYPE_ALL)
			end)
			estimate = estimate + (okEst and type(est) == "number" and est or 0)
			local atk = DuelRules.AttackDps(ally, target)
			if atk == nil then
				attackKnown = false
			else
				attackDps = attackDps + atk
			end
		end
	end
	local toKill = DuelRules.ToKill(target:GetHealth(), estimate, attackKnown and attackDps or nil)
	r.toKill = toKill + Rules.Travel(r.dist, bot:GetAttackRange(), bot:GetCurrentMovementSpeed())
	local okHis, his = pcall(function()
		return target:GetEstimatedDamageToTarget(true, bot, DuelRules.ESTIMATE_SECONDS, DAMAGE_TYPE_ALL)
	end)
	local hisDps = okHis and type(his) == "number" and his / DuelRules.ESTIMATE_SECONDS or 0
	r.toDie = bot:GetHealth() / math.max(1, hisDps)
	r.est, r.atk, r.allies = estimate, attackKnown and attackDps or -1, allies
	return r
end

local function Act(bot, run, now)
	run.untilAt = now + 0.5
	run.thinkAt = now
	bot:SetTarget(run.target)
	bot:Action_AttackUnit(run.target, true)
	return true
end

local function KeepChase(bot, run, lane, now)
	local target = run.target
	-- Checked before the stale read: a chaser that died ends lost (seen at its next push think), a target that died
	-- while another mode had the bot ends kill.
	local deaths = Deaths(bot)
	if deaths ~= nil and run.deaths ~= nil and deaths > run.deaths then
		EndChase(bot, run, "lost", "died", now, nil)
		return false
	end
	if target == nil or target:IsNull() or not target:IsAlive() then
		EndChase(bot, run, "kill", "kill", now, nil)
		return false
	end
	if now - (run.thinkAt or now) > 1 or run.lane ~= lane then
		EndChase(bot, run, "leave", "mode", now, nil)
		return false
	end
	if Fu.CanNotUseAction(bot) then
		run.untilAt = now + 0.5
		run.thinkAt = now
		return true
	end
	if now < run.readAt and target ~= nil and not target:IsNull() and target:IsAlive() then
		return Act(bot, run, now)
	end
	run.readAt = now + CHASE_READ_EVERY
	local alive = (target ~= nil and not target:IsNull() and target:IsAlive()) == true
	-- Out of sight, or he can no longer be hit (invulnerable, attack immune): why=unseen.
	local seen = (alive and target:CanBeSeen() and Fu.CanBeAttacked(target)) == true
	local s = { alive = alive, seen = seen, hp = Fu.GetHP(bot), lasted = now - run.startedAt }
	local gate = GateRead(GetTeam(), lane, now)
	s.unaccounted, s.giveUp = gate.unaccounted, gate.giveUp
	local r = nil
	if alive and seen then
		r = ChaseRead(bot, target, now)
		s.others, s.covered, s.toKill, s.toDie, s.dist = r.others, r.covered, r.toKill, r.toDie, r.dist
		s.towerHit = r.towerHit
	end
	local keep, why = Rules.ChaseKeep(s)
	if not keep then
		local result = why == "kill" and "kill" or (why == "low" and "lost" or "leave")
		EndChase(bot, run, result, why, now, r)
		return false
	end
	return Act(bot, run, now)
end

local function LogSkip(bot, target, why, r, now)
	if now < (bot._pushChaseSkipLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._pushChaseSkipLogAt = now + 10
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s chase-skip why=%s target=%s dist=%d hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f",
			now,
			Short(bot),
			why,
			Short(target),
			math.floor(r.dist or -1),
			Fu.GetHP(bot),
			Fu.GetHP(target),
			r.toKill or -1,
			r.toDie or -1
		)
	)
end

-- The chase gate's skip (why=unaccounted|give-up): when the gate's answer changes for this bot, else every 10 s at most.
local function LogGate(bot, target, gate, lane, now)
	if Fu.IsMeepoClone(bot) then
		return
	end
	if gate.why == bot._pushChaseGateWhy and now < (bot._pushChaseGateLogAt or -999) then
		return
	end
	bot._pushChaseGateWhy = gate.why
	bot._pushChaseGateLogAt = now + 10
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s chase-skip why=%s unaccounted=%d giveUp=%s target=%s lane=%d dist=%d hp=%.2f targetHp=%.2f",
			now,
			Short(bot),
			gate.why,
			gate.unaccounted or -1,
			gate.giveUp and "yes" or "no",
			Short(target),
			lane,
			math.floor(GetUnitToUnitDistance(bot, target)),
			Fu.GetHP(bot),
			Fu.GetHP(target)
		)
	)
end

-- Push mode Think, before Push.PushThink: a running chase acts (attack its target), else a start scan at most every
-- CHASE_SCAN_EVERY. Returns true when it acted (PushThink is skipped this think).
function PushDive.ChaseThink(bot, lane)
	local now = DotaTime()
	local run = bot._pushChase
	if run ~= nil then
		local okKeep, kept = pcall(KeepChase, bot, run, lane, now)
		if okKeep then
			return kept
		end
		bot._pushChase = nil
		if not bot._pushChaseErr then
			bot._pushChaseErr = true
			print(string.format("[SHy-ERROR] t=%.0f %s push-dive chase-keep: %s", now, Short(bot), tostring(kept)))
		end
		return false
	end
	if now < (bot._pushChaseScanAt or -999) or now < (bot._pushChaseCooldownUntil or -999) then
		return false
	end
	bot._pushChaseScanAt = now + CHASE_SCAN_EVERY
	if
		now < 0
		or Fu.CanNotUseAction(bot)
		or bot:IsIllusion()
		or Fu.GetHP(bot) < Rules.CHASE_MIN_HP
		or Finishing(bot, now)
	then
		return false
	end
	local okStart, started = pcall(function()
		local best, bestRead, gate = nil, nil, nil
		for _, enemy in ipairs(bot:GetNearbyHeroes(Rules.CHASE_RANGE, true, BOT_MODE_NONE) or {}) do
			if
				Fu.IsValidHero(enemy)
				and enemy:CanBeSeen()
				and Fu.CanBeAttacked(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
				and Fu.GetHP(enemy) <= Rules.CHASE_HURT_HP
			then
				-- The gate first (once per scan, only with a hurt hero in range): a closed gate skips the estimates.
				gate = gate or GateRead(GetTeam(), lane, now)
				if not gate.open then
					LogGate(bot, enemy, gate, lane, now)
				else
					local r = ChaseRead(bot, enemy, now)
					local go, why = Rules.ChaseStart({
						towerHit = r.towerHit,
						hp = Fu.GetHP(bot),
						targetHp = Fu.GetHP(enemy),
						others = r.others,
						covered = r.covered,
						toKill = r.toKill,
						toDie = r.toDie,
						dist = r.dist,
						unaccounted = gate.unaccounted,
						giveUp = gate.giveUp,
					})
					if go and (bestRead == nil or r.toKill < bestRead.toKill) then
						best, bestRead = enemy, r
					elseif not go then
						LogSkip(bot, enemy, why, r, now)
					end
				end
			end
		end
		if gate ~= nil and gate.open then
			-- The next closed gate logs at once (the skip line prints once per change of the gate's answer).
			bot._pushChaseGateWhy = nil
		end
		if best == nil or Ordered(bot, lane) then
			return false
		end
		local newRun = {
			target = best,
			name = Short(best),
			lane = lane,
			startedAt = now,
			readAt = now + CHASE_READ_EVERY,
			deaths = Deaths(bot),
		}
		bot._pushChase = newRun
		if not Fu.IsMeepoClone(bot) then
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s chase-start target=%s lane=%d dist=%d hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f allies=%d est=%d atk=%d unaccounted=%d",
					now,
					Short(bot),
					newRun.name,
					lane,
					math.floor(bestRead.dist),
					Fu.GetHP(bot),
					Fu.GetHP(best),
					bestRead.toKill,
					bestRead.toDie,
					bestRead.allies,
					math.floor(bestRead.est),
					math.floor(bestRead.atk),
					gate ~= nil and gate.unaccounted or -1
				)
			)
		end
		return Act(bot, newRun, now)
	end)
	if not okStart then
		if not bot._pushChaseErr then
			bot._pushChaseErr = true
			print(string.format("[SHy-ERROR] t=%.0f %s push-dive chase-start: %s", now, Short(bot), tostring(started)))
		end
		return false
	end
	return started == true
end

return PushDive
