-- Shared timing/discovery for lotus pools and wisdom shrines.
local MapObjectives = {}

local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")

local cachedLotus = { at = -999, units = {} }
local cachedWisdom = { at = -999, units = {} }

local function IsTurbo()
	if GetGameMode() == GAMEMODE_TURBO or GetGameMode() == 23 then
		return true
	end
	return Utils.IsModeTurbo and Utils.IsModeTurbo() or false
end

-- Seconds until the next clock mark for a fixed interval (first spawn == interval).
function MapObjectives.SecondsToNextMark(intervalSeconds)
	local now = DotaTime()
	if now < 0 then
		return intervalSeconds - now
	end
	local nextMark = math.ceil(now / intervalSeconds) * intervalSeconds
	if nextMark < intervalSeconds then
		nextMark = intervalSeconds
	end
	if math.abs(now - nextMark) < 0.05 then
		return 0
	end
	if nextMark <= now then
		nextMark = nextMark + intervalSeconds
	end
	return nextMark - now
end

function MapObjectives.LotusInterval()
	return IsTurbo() and 90 or 180
end

function MapObjectives.WisdomInterval()
	return IsTurbo() and 210 or 420
end

-- True in the contest window around a spawn/activation mark.
-- arriveEarly: start walking this many seconds before the mark
-- stayAfter: keep desire this many seconds after the mark
function MapObjectives.InMarkWindow(intervalSeconds, arriveEarly, stayAfter)
	local now = DotaTime()
	if now < -5 then
		return false, 9999
	end
	arriveEarly = arriveEarly or 35
	stayAfter = stayAfter or 18
	local toNext = MapObjectives.SecondsToNextMark(intervalSeconds)
	local sinceLast = intervalSeconds - toNext
	if toNext <= arriveEarly then
		return true, toNext
	end
	if sinceLast <= stayAfter and now >= intervalSeconds - 1 then
		return true, -sinceLast
	end
	return false, toNext
end

-- How early to leave for an objective, scaled by walk distance.
-- Nearby → ~8s early; far (~6k) → ~25s; hard cap so they never camp minutes early.
function MapObjectives.ArriveEarlyForDistance(dist, bot)
	dist = dist or 0
	local moveSpeed = 320
	if bot ~= nil and bot.GetCurrentMovementSpeed then
		local speed = bot:GetCurrentMovementSpeed()
		if type(speed) == "number" and speed > 200 then
			moveSpeed = speed
		end
	end
	-- travel time + small pathing buffer
	local early = dist / moveSpeed + 5
	if early < 8 then
		return 8
	end
	if early > 28 then
		return 28
	end
	return early
end

local function ScanUnits(cache, unitName)
	if DotaTime() - cache.at < 2.0 and #cache.units > 0 then
		return cache.units
	end
	local found = {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL) or {}) do
		if unit ~= nil and unit.GetUnitName and unit:GetUnitName() == unitName then
			found[#found + 1] = unit
		end
	end
	cache.at = DotaTime()
	cache.units = found
	return found
end

function MapObjectives.GetLotusPoolLocations()
	local units = ScanUnits(cachedLotus, "npc_dota_lotus_pool")
	if #units >= 1 then
		local locs = {}
		for i = 1, #units do
			locs[i] = units[i]:GetLocation()
		end
		return locs, units
	end
	local pools = Utils.LotusPools or {}
	return {
		pools.top or Vector(-7264, 4493, 256),
		pools.bottom or Vector(7788, -4121, 256),
	}, nil
end

function MapObjectives.GetWisdomShrineLocations()
	local units = ScanUnits(cachedWisdom, "npc_dota_xp_fountain")
	if #units >= 1 then
		local locs = {}
		for i = 1, #units do
			locs[i] = units[i]:GetLocation()
		end
		return locs, units
	end
	local runes = Utils.WisdomRunes or {}
	return {
		runes[TEAM_RADIANT] or Vector(-8126, -320, 256),
		runes[TEAM_DIRE] or Vector(8319, 266, 256),
	}, nil
end

function MapObjectives.PickClosestLocation(bot, locations)
	local best = nil
	local bestDist = 99999
	for i = 1, #locations do
		local loc = locations[i]
		if loc ~= nil then
			local distance = GetUnitToLocationDistance(bot, loc)
			if distance < bestDist then
				bestDist = distance
				best = loc
			end
		end
	end
	return best, bestDist
end

-- Prefer the pool on the bot's lane side; fall back to nearest if that is too far.
function MapObjectives.PickLotusForBot(bot, locations)
	if locations == nil or #locations == 0 then
		return nil, 99999
	end
	if #locations == 1 then
		return locations[1], GetUnitToLocationDistance(bot, locations[1])
	end
	local top, bottom = locations[1], locations[2]
	-- Normalize by y so "top" is the northern pool.
	if top.y < bottom.y then
		top, bottom = bottom, top
	end
	local lane = bot:GetAssignedLane()
	local prefer = nil
	if lane == LANE_TOP then
		prefer = top
	elseif lane == LANE_BOT then
		prefer = bottom
	end
	local closest, closestDist = MapObjectives.PickClosestLocation(bot, locations)
	if prefer ~= nil then
		local preferDist = GetUnitToLocationDistance(bot, prefer)
		local maxWalk = MapObjectives.MaxWalk(bot)
		-- Lane-side pool only if reachable; otherwise take whichever is closer.
		if preferDist <= maxWalk + 600 then
			return prefer, preferDist
		end
	end
	return closest, closestDist
end

-- Team shrine first (Radiant west / Dire east), else nearest.
function MapObjectives.PickWisdomForBot(bot, locations)
	if locations == nil or #locations == 0 then
		return nil, 99999
	end
	local team = GetTeam()
	local preferred = nil
	if team == TEAM_RADIANT then
		-- Radiant shrine is the western one (negative x).
		for i = 1, #locations do
			if preferred == nil or locations[i].x < preferred.x then
				preferred = locations[i]
			end
		end
	else
		for i = 1, #locations do
			if preferred == nil or locations[i].x > preferred.x then
				preferred = locations[i]
			end
		end
	end
	if preferred ~= nil then
		return preferred, GetUnitToLocationDistance(bot, preferred)
	end
	return MapObjectives.PickClosestLocation(bot, locations)
end

-- True if this bot is the best living ally to take the objective (one bot per spot).
function MapObjectives.IsBestAllyForLocation(bot, loc, scoreFn, botsOnly)
	if loc == nil then
		return false
	end
	local bestBot = bot
	local bestScore = scoreFn(bot, loc)
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= nil
			and ally ~= bot
			and ally:IsAlive()
			and ally:IsHero()
			and not ally:IsIllusion()
			and not (botsOnly and ally.IsBot and not ally:IsBot())
		then
			local score = scoreFn(ally, loc)
			if score > bestScore then
				bestScore = score
				bestBot = ally
			end
		end
	end
	return bestBot == bot
end

function MapObjectives.DangerousObjective(bot, loc, enemyRange)
	enemyRange = enemyRange or 1400
	local enemies = bot:GetNearbyHeroes(enemyRange, true, BOT_MODE_NONE) or {}
	local allies = bot:GetNearbyHeroes(enemyRange, false, BOT_MODE_NONE) or {}
	if #enemies >= #allies + 1 and GetUnitToLocationDistance(bot, loc) > 600 then
		return true
	end
	local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	if bot:WasRecentlyDamagedByAnyHero(2.0) and hp < 0.4 then
		return true
	end
	return false
end

function MapObjectives.TeamInCrisis(bot)
	local ancient = GetAncient(GetTeam())
	if
		ancient ~= nil
		and Utils.CountEnemyHeroesNear
		and Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2800) >= 1
	then
		return true
	end
	if Utils.CountEnemyHeroesOnHighGround and Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 2 then
		return true
	end
	return false
end

-- Map width is ~16k units; pools/shrines often sit ~3–5k from a lane.
MapObjectives.WALK_NEAR = 3200
MapObjectives.WALK_IDLE = 5200 -- enough to leave lane for a lotus/shrine mark
MapObjectives.WALK_WINDOW = 6000 -- designated picker during the spawn window

function MapObjectives.IsIdleForObjective(bot)
	if bot == nil or not bot:IsAlive() then
		return false
	end
	local mode = bot:GetActiveMode()
	local desire = bot:GetActiveModeDesire() or 0
	if mode == BOT_MODE_ATTACK or mode == BOT_MODE_RETREAT or mode == BOT_MODE_DEFEND_ALLY then
		return false
	end
	if
		mode == BOT_MODE_PUSH_TOWER_TOP
		or mode == BOT_MODE_PUSH_TOWER_MID
		or mode == BOT_MODE_PUSH_TOWER_BOT
		or mode == BOT_MODE_DEFEND_TOWER_TOP
		or mode == BOT_MODE_DEFEND_TOWER_MID
		or mode == BOT_MODE_DEFEND_TOWER_BOT
		or mode == BOT_MODE_ROSHAN
		or mode == BOT_MODE_TEAM_ROAM
	then
		return false
	end
	local enemies = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
	if #enemies > 0 then
		return false
	end
	-- Busy farming/laning with strong desire: stay local only.
	if (mode == BOT_MODE_FARM or mode == BOT_MODE_LANING) and desire >= BOT_MODE_DESIRE_HIGH then
		return false
	end
	return true
end

function MapObjectives.MaxWalk(bot, inWindow)
	if inWindow then
		return MapObjectives.WALK_WINDOW
	end
	if MapObjectives.IsIdleForObjective(bot) then
		return MapObjectives.WALK_IDLE
	end
	return MapObjectives.WALK_NEAR
end

-- Free one slot so a lotus can land (early bags are often full of consumables).
-- A free main slot for a lotus: swap the cheapest main-slot item (not a key item) into an empty
-- backpack slot. Called when a lotus trip fails only on room (game 023, 3:01-3:04: Disruptor by
-- the bottom pool, "room"). It used to sell (shop only), was never called, and counted the
-- backpack as room.
function MapObjectives.EnsureInventorySlot(bot)
	if bot == nil then
		return false
	end
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	if Item.GetEmptyNonBackpackInventoryAmount(bot) > 0 then
		return true
	end
	local keep = {
		item_aegis = true,
		item_rapier = true,
		item_gem = true,
		item_cheese = true,
		item_refresher_shard = true,
		item_tpscroll = true,
		item_ward_observer = true,
		item_ward_sentry = true,
		item_ward_dispenser = true,
		item_smoke_of_deceit = true,
		item_grisgris = true,
		-- Cast from a main slot only. Game 032, 11:38-11:51: Grimstroke's lotus "room" check parked
		-- his Dust (the cheapest item) in the backpack, and Mirana's ult went undusted.
		item_dust = true,
		item_roshans_banner = true,
		item_blood_grenade = true,
	}
	local pack = nil
	for slot = 6, 8 do
		if bot:GetItemInSlot(slot) == nil then
			pack = slot
			break
		end
	end
	if pack == nil then
		return false
	end
	local best, bestCost = nil, 999999
	for slot = 0, 5 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			if not keep[name] and not string.find(name, "token", 1, true) then
				local cost = Item.SwapOutValue(name)
				if cost < bestCost then
					bestCost = cost
					best = slot
				end
			end
		end
	end
	if best == nil then
		return false
	end
	bot:ActionImmediate_SwapItems(best, pack)
	return true
end

local function UtilsPos(bot)
	local ok, Utils = pcall(require, GetScriptDirectory() .. "/lib/func_utils")
	if ok and Utils and Utils.GetPosition then
		return Utils.GetPosition(bot)
	end
	return 3
end

-- Lane support contests his side's lotus pool in the laning phase (user call). Game 032, 3:00:
-- the top lotus spawned with Doom and Mirana ~2000 away in the top lane; lane-push, pool-foes and
-- not-best kept both in lane, and Dire took it later. A pos 4/5 bot assigned to top or bottom is the
-- contester for that side's pool (top pool: y > 0). Once the laning phase ends this is off; the
-- later pickup (passing by, pushing with the wave) is still to be designed.
function MapObjectives.IsLotusContester(bot, loc)
	-- Valve's own lotus mode on trial (#456): no lane-busy exemption for a trip of ours.
	if require(GetScriptDirectory() .. "/lib/systems/objective_native").TrialOn() then
		return false
	end
	local okL, laning = pcall(function()
		return require(GetScriptDirectory() .. "/lib/func_utils").IsInLaningPhase()
	end)
	if not (okL and laning) or bot == nil or not bot:IsAlive() then
		return false
	end
	local pos = UtilsPos(bot)
	if pos ~= 4 and pos ~= 5 then
		return false
	end
	local lane = bot:GetAssignedLane()
	if lane ~= LANE_TOP and lane ~= LANE_BOT then
		return false
	end
	if loc == nil then
		loc = MapObjectives.PickLotusForBot(bot, MapObjectives.GetLotusPoolLocations())
	end
	if loc == nil then
		return false
	end
	return (lane == LANE_TOP) == (loc.y > 0)
end

-- Team memory for a pool: a teammate stood in it this spawn cycle and left it (empty, a stalled
-- pluck, or a full inventory).
function MapObjectives.LotusCheckedThisMark(loc)
	local mark = math.floor(math.max(0, DotaTime()) / MapObjectives.LotusInterval()) * MapObjectives.LotusInterval()
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member._lotusSkipMark == mark
			and member._lotusSkipPool ~= nil
			and (member._lotusSkipPool - loc):Length2D() < 1000
		then
			return true
		end
	end
	return false
end

-- Game data: a Healing Lotus restores 125 HP and 125 mana (replenish_amount), so low mana counts.
function MapObjectives.LotusNeedy(hero)
	if hero == nil or not hero:IsAlive() then
		return false
	end
	local hp = hero:GetHealth() / math.max(1, hero:GetMaxHealth())
	-- #410: a hero without a mana pool (Huskar: GetMaxMana() is 0) read as 0 mana, so it always "needed" the lotus.
	local mp = hero:GetMaxMana() > 0 and hero:GetMana() / hero:GetMaxMana() or 1
	return hp < 0.5 or mp < 0.35
end
function MapObjectives.LotusScore(hero, loc)
	if hero == nil or not hero:IsAlive() then
		return -99999
	end
	local dist = GetUnitToLocationDistance(hero, loc)
	if dist > MapObjectives.MaxWalk(hero, true) + 400 then
		return -99999
	end
	local pos = UtilsPos(hero)
	local score = 10000 - dist
	-- The hero already on the bank takes it. A support still walking in should not steal the job.
	if dist <= 500 then
		score = score + 4000
	end
	-- Supports hold healing lotuses; strongly prefer them at the pool.
	if pos >= 4 then
		score = score + 1200
	elseif pos == 3 then
		score = score + 350
	elseif pos == 2 then
		score = score + 80
	else
		score = score - 400
	end
	local hp = hero:GetHealth() / math.max(1, hero:GetMaxHealth())
	local mp = hero:GetMaxMana() > 0 and hero:GetMana() / hero:GetMaxMana() or 1
	if MapObjectives.LotusNeedy(hero) then
		-- Needs it now (a lotus restores HP and mana): ahead of a support's +1200.
		score = score + 1500
	elseif hp < 0.7 or mp < 0.45 then
		score = score + 250
	end
	-- A full main inventory takes a lotus only when it needs one (it makes room then), so the pick
	-- goes to a teammate with a free slot instead of a bot that will log why=room and stay.
	if not MapObjectives.LotusNeedy(hero) then
		local Item = require(GetScriptDirectory() .. "/lib/systems/item")
		if Item.GetEmptyNonBackpackInventoryAmount(hero) <= 0 then
			score = score - 3000
		end
	end
	-- Already carrying a lotus: slightly less need to contest again.
	if
		hero:FindItemSlot("item_famango") >= 0
		or hero:FindItemSlot("item_great_famango") >= 0
		or hero:FindItemSlot("item_greater_famango") >= 0
	then
		score = score - 350
	end
	if not hero:IsBot() and dist < 2200 then
		score = score + 2000
	end
	return score
end

function MapObjectives.WisdomScore(hero, loc)
	if hero == nil or not hero:IsAlive() then
		return -99999
	end
	local dist = GetUnitToLocationDistance(hero, loc)
	if dist > MapObjectives.MaxWalk(hero, true) + 400 then
		return -99999
	end
	local pos = UtilsPos(hero)
	local score = 10000 - dist
	score = score + (30 - hero:GetLevel()) * 80
	if pos >= 4 then
		score = score + 400
	elseif pos == 3 then
		score = score + 300
	elseif pos == 1 then
		score = score - 150
	end
	local hp = hero:GetHealth() / math.max(1, hero:GetMaxHealth())
	if hp < 0.45 then
		score = score - 600
	end
	if not hero:IsBot() and dist < 2200 then
		score = score + 2500
	end
	return score
end

local function LotusCharges(bot)
	local totalCharges = 0
	for slot = 0, 16 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and item.GetName ~= nil then
			local name = item:GetName()
			if name == "item_famango" or name == "item_great_famango" or name == "item_greater_famango" then
				local charges = 1
				if item.GetCurrentCharges ~= nil then
					local currentCharges = item:GetCurrentCharges()
					if type(currentCharges) == "number" and currentCharges > charges then
						charges = currentCharges
					end
				end
				totalCharges = totalCharges + charges
			end
		end
	end
	return totalCharges
end

-- The bot's Healing Lotus charges (main slots, backpack, stash): objective_native.lua reads them before and after a
-- Valve lotus visit (#456).
MapObjectives.LotusCharges = LotusCharges

function MapObjectives.LotusCountOnUnit(pool)
	-- CanBeSeen() stays true on npc_dota_lotus_pool while it is fogged, and
	-- NumModifiers then prints a developer warning every think. The stack is
	-- not readable. Callers treat nil as "unknown" and use the in-ring timeout.
	return nil
end

function MapObjectives.LotusCountNear(loc, units)
	if loc == nil or units == nil then
		return nil
	end
	local best = nil
	local bestDist = 800
	for i = 1, #units do
		local pool = units[i]
		if pool ~= nil and pool.GetLocation ~= nil then
			local dist = GetUnitToLocationDistance(pool, loc)
			if dist < bestDist then
				bestDist = dist
				best = pool
			end
		end
	end
	if best == nil then
		return nil
	end
	return MapObjectives.LotusCountOnUnit(best)
end

-- True once this spawn's lotus should already be in the pool.
function MapObjectives.LotusSpawnOpen()
	local interval = MapObjectives.LotusInterval()
	local now = DotaTime()
	if now < interval - 1 then
		return false
	end
	local mark = math.floor(now / interval) * interval
	return mark >= interval and now >= mark
end

-- Inside the ring: a lotus that never arrives was taken or the pool is empty.
-- Time spent waiting for the mark does not count, or they walk off as it spawns.
function MapObjectives.LotusPluckStalled(bot, enemyInRing)
	if not MapObjectives.LotusSpawnOpen() then
		bot._lotusHaveAt = nil
		return false
	end
	local have = LotusCharges(bot)
	local now = DotaTime()
	if bot._lotusHave ~= have or bot._lotusHaveAt == nil then
		bot._lotusHave = have
		bot._lotusHaveAt = now
	end
	local limit = enemyInRing and 8 or 6
	return now - bot._lotusHaveAt >= limit
end

local function EnemyOnPoint(bot, loc, radius)
	local enemies = bot:GetNearbyHeroes(radius + 200, true, BOT_MODE_NONE) or {}
	for i = 1, #enemies do
		local enemy = enemies[i]
		if
			enemy ~= nil
			and enemy:IsAlive()
			and not enemy:IsIllusion()
			and GetUnitToLocationDistance(enemy, loc) <= radius
		then
			return enemy
		end
	end
	return nil
end

local function EnemyInLotusRing(bot, loc)
	local enemies = bot:GetNearbyHeroes(900, true, BOT_MODE_NONE) or {}
	for i = 1, #enemies do
		local enemy = enemies[i]
		if
			enemy ~= nil
			and enemy:IsAlive()
			and not enemy:IsIllusion()
			and GetUnitToLocationDistance(enemy, loc) <= 380
		then
			return true
		end
	end
	return false
end

-- A Meepo body that is not the team-slot hero: its per-bot debug lines repeat the main Meepo's.
local function IsMeepoCloneBot(bot)
	if bot:GetUnitName() ~= "npc_dota_hero_meepo" then
		return false
	end
	for slot = 1, 5 do
		if GetTeamMember(slot) == bot then
			return false
		end
	end
	return true
end
-- Attack or cast without leaving the pluck ring. Standing still is only for the pickup itself.
local function MarkLotusDo(bot, name)
	bot._lotusDo = name
	if name == bot._lotusDoPrev or IsMeepoCloneBot(bot) then
		return
	end
	bot._lotusDoPrev = name
	local ok, err = pcall(function()
		local pos = bot:GetLocation()
		local hero = string.gsub(bot:GetUnitName() or "?", "npc_dota_hero_", "")
		local team = GetTeam() == TEAM_RADIANT and "r" or "d"
		print(string.format("[SHy-LOTUS] %s/%s t=%.1f do=%s xy=%.0f,%.0f", hero, team, DotaTime(), name, pos.x, pos.y))
	end)
	if not ok then
		print("[SHy-LOTUS] err " .. tostring(err))
	end
end
local function ActInsideLotus(bot, loc)
	if bot:IsCastingAbility() or bot:IsChanneling() then
		MarkLotusDo(bot, "channel")
		return
	end
	local action = bot:GetCurrentActionType()
	if action == BOT_ACTION_TYPE_USE_ABILITY then
		MarkLotusDo(bot, "ability")
		return
	end
	local range = bot:GetAttackRange() + 80
	local heroes = bot:GetNearbyHeroes(range, true, BOT_MODE_NONE) or {}
	for i = 1, #heroes do
		local hero = heroes[i]
		if hero ~= nil and hero:IsAlive() and not hero:IsIllusion() and GetUnitToUnitDistance(bot, hero) <= range then
			if bot:GetAttackTarget() ~= hero then
				bot:Action_AttackUnit(hero, true)
			end
			MarkLotusDo(bot, "hit")
			return
		end
	end
	-- Stop the walk-in order once, so it does not carry the hero out of the ring.
	-- Chasing a camp here walks them out before the lotus plucks.
	if action == BOT_ACTION_TYPE_MOVE_TO then
		bot:Action_ClearActions(true)
		MarkLotusDo(bot, "clear")
		return
	end
	MarkLotusDo(bot, "hold")
end

local T1_BY_LANE = {
	[LANE_TOP] = TOWER_TOP_1,
	[LANE_MID] = TOWER_MID_1,
	[LANE_BOT] = TOWER_BOT_1,
}

local function LivingT1(lane)
	local id = T1_BY_LANE[lane]
	if id == nil then
		return nil
	end
	local tower = GetTower(GetTeam(), id)
	if tower ~= nil and tower:IsAlive() then
		return tower
	end
	return nil
end

local function CreepsPushingTower(tower)
	if tower == nil then
		return false
	end
	local creeps = GetUnitList(UNIT_LIST_ENEMY_CREEPS)
	if creeps == nil then
		return false
	end
	local creepCount = 0
	for _, creep in pairs(creeps) do
		if
			creep ~= nil
			and creep:IsAlive()
			and not creep:IsIllusion()
			and GetUnitToUnitDistance(creep, tower) <= 1100
		then
			creepCount = creepCount + 1
			if creepCount >= 2 then
				return true
			end
		end
	end
	return false
end

local function HeroesNearLoc(loc, radius)
	if loc == nil then
		return 0
	end
	local radiusSq = radius * radius
	local enemyCount = 0
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info and info[1]
			if seen ~= nil and seen.location ~= nil and seen.time_since_seen ~= nil and seen.time_since_seen <= 1.0 then
				local dx = seen.location.x - loc.x
				local dy = seen.location.y - loc.y
				if dx * dx + dy * dy <= radiusSq then
					enemyCount = enemyCount + 1
				end
			end
		end
	end
	return enemyCount
end

-- A lotus trip while a T1 is being hit, or while heroes are already at the pool.
-- Returns a short reason, or nil when the walk is fine.
-- Writes this bot's lotus results to the team board (lotus_board.lua), from outside the stand code so it reads the
-- same with any stand version:
--   a pickup: the bot's Healing Lotus value (LotusBoard.LotusValue, merge-safe) rose within PICKUP_DIST of a pool;
--   a stand's end: the bot's lotus skip mark was set for this spawn by a stand result (do=stalled on main; taken / gone
--             / cap with the take-and-wait stand of PR #190). A full inventory (do=full) is not a check.
local BOARD_PICKUP_DIST = 400
local BOARD_STAND_ENDS = { stalled = true, taken = true, gone = true, cap = true }
function MapObjectives.LotusBoardWatch(bot)
	if IsMeepoCloneBot(bot) then
		return
	end
	local LotusBoard = require(GetScriptDirectory() .. "/lib/systems/lotus_board")
	local now = DotaTime()
	local interval = MapObjectives.LotusInterval()
	local have = LotusBoard.LotusValue(bot)
	if bot._lotusBoardHave ~= nil and have > bot._lotusBoardHave then
		local ploc, pdist = MapObjectives.PickClosestLocation(bot, (MapObjectives.GetLotusPoolLocations()))
		if ploc ~= nil and type(pdist) == "number" and pdist <= BOARD_PICKUP_DIST then
			LotusBoard.NoteTaken(GetTeam(), ploc, now, interval)
			bot._lotusBoardTookAt = now
		end
	end
	bot._lotusBoardHave = have
	local mark = math.floor(math.max(0, now) / interval) * interval
	if
		bot._lotusSkipMark == mark
		and bot._lotusSkipPool ~= nil
		and bot._lotusBoardEndMark ~= mark
		and BOARD_STAND_ENDS[bot._lotusDo or ""]
	then
		bot._lotusBoardEndMark = mark
		local tookAny = bot._lotusBoardTookAt ~= nil and now - bot._lotusBoardTookAt <= 30
		LotusBoard.NoteEmpty(GetTeam(), bot._lotusSkipPool, now, interval, tookAny)
	end
end

-- Looks at the closest pool outside its spawn window (#32, game 183; the team board is lotus_board.lua):
--   "pushed-look": in the laning phase, our wave in this hero's lane at the enemy T1 (lane_pull_rules.lua PushedLook);
--   "check": any phase, the team has not stood in the pool for LotusBoard.STALE s and this hero is not busy
--            (LotusBoard.CheckIn: maintainer, "hero near lotus pool will check if the nearby pool last check was long
--            time ago and they are not in the middle of other priority desire").
-- Writes what this hero sees of the pool to the board. Returns the look's kind (nil: none), the pool and its record.
function MapObjectives.LotusLook(bot, laningNow)
	local LotusBoard = require(GetScriptDirectory() .. "/lib/systems/lotus_board")
	local PullRules = require(GetScriptDirectory() .. "/lib/systems/lane_pull_rules")
	local now = DotaTime()
	local interval = MapObjectives.LotusInterval()
	local ploc, pdist = MapObjectives.PickClosestLocation(bot, (MapObjectives.GetLotusPoolLocations()))
	if
		ploc == nil
		or type(pdist) ~= "number"
		or pdist > math.max(PullRules.PUSHED_LOOK_RANGE, LotusBoard.CHECK_DIST)
	then
		return nil
	end
	local foesNow = HeroesNearLoc(ploc, LotusBoard.FOES_DIST)
	local okVis, visible = pcall(IsLocationVisible, ploc)
	local seen = pdist <= LotusBoard.SEEN_DIST or okVis and visible == true
	local rec = LotusBoard.NoteSeen(GetTeam(), ploc, now, seen, foesNow)
	local me = bot:GetPlayerID()
	local claimed = rec.claimBy ~= nil and rec.claimBy ~= me and now < (rec.claimUntil or -999)
	local checked = MapObjectives.LotusCheckedThisMark(ploc) or LotusBoard.ExpectedStock(rec, now, interval) < 1
	if laningNow and pdist <= PullRules.PUSHED_LOOK_RANGE then
		local okPull, LanePull = pcall(require, GetScriptDirectory() .. "/lib/systems/lane_pull")
		if okPull and LanePull ~= nil then
			local okPushed, pushed = pcall(LanePull.LanePushed, bot:GetAssignedLane())
			pushed = okPushed and pushed == true
			local ok, why = PullRules.PushedLook({
				pushed = pushed,
				pulling = LanePull.IsActive(bot),
				poolDist = pdist,
				poolFoes = foesNow,
				checked = checked or claimed,
			})
			if pushed then
				LotusBoard.Log(bot, rec, now, interval, "pushed-look", why)
			end
			if ok then
				return "pushed-look", ploc, rec
			end
		end
	end
	local okD, activeDesire = pcall(function()
		return bot:GetActiveModeDesire()
	end)
	local okM, activeMode = pcall(function()
		return bot:GetActiveMode()
	end)
	activeDesire = okD and type(activeDesire) == "number" and activeDesire or 0
	-- Live game 188 (LotusBoard.PushNear): pushing the pool's own lane, the team's pick may still check in.
	local hpNow = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	local pushMode = LotusBoard.PushModeFor(rec.side)
	local isPick = false
	if okM and pushMode ~= nil and activeMode == pushMode and hpNow >= LotusBoard.PUSH_NEAR_HP then
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		local cands = {}
		for slot = 1, 5 do
			local ally = GetTeamMember(slot)
			if
				ally ~= nil
				and not ally:IsNull()
				and ally:IsAlive()
				and not ally:IsIllusion()
				and ally:GetActiveMode() == pushMode
				and ally:GetHealth() / math.max(1, ally:GetMaxHealth()) >= LotusBoard.PUSH_NEAR_HP
			then
				local allyDist = GetUnitToLocationDistance(ally, ploc)
				if allyDist <= LotusBoard.CHECK_DIST then
					cands[#cands + 1] = { id = ally:GetPlayerID(), pos = Fu.GetPosition(ally), dist = allyDist }
				end
			end
		end
		isPick = LotusBoard.PushNearPick(cands) == me
		bot._lotusPushDesire = activeDesire
	end
	local walkingPushNear = okM and activeMode == BOT_MODE_RUNE and bot._lotusWhy == "push-near"
	local ok, why, marks = LotusBoard.CheckIn({
		rec = rec,
		now = now,
		interval = interval,
		dist = pdist,
		foesNow = foesNow,
		me = me,
		activeDesire = activeDesire,
		activeIsLotus = okM and activeMode == BOT_MODE_RUNE and (bot._lotusWhy == "check" or walkingPushNear),
		activeMode = okM and activeMode or nil,
		pushMode = pushMode,
		hp = hpNow,
		isPick = isPick,
	})
	-- The walk it started keeps its reason (and its desire) until the take or a skip.
	if ok and walkingPushNear and hpNow >= LotusBoard.PUSH_NEAR_KEEP_HP then
		why = "push-near"
	end
	if ok then
		-- A new push-near check-in asks the walk checks with a margin (game 189: 12 check-ins, 0 takes, each stopped a
		-- few seconds later by `skip why=hp|wave`): walk_safety.lua LotusBlock strict.
		local strict = why == "push-near" and not walkingPushNear
		local okW, walkBlock =
			pcall(require(GetScriptDirectory() .. "/lib/systems/walk_safety").LotusBlock, bot, ploc, false, strict)
		if okW and walkBlock ~= nil then
			ok, why = false, "unsafe"
		end
	end
	if ok and why == "push-near" and not walkingPushNear then
		LotusBoard.PushNearClaim(rec, me, now)
	end
	if why ~= "far" and why ~= "fresh" and why ~= "empty" and why ~= "no-spawn" then
		LotusBoard.LogCheck(bot, rec, now, ok, why, marks, activeDesire, okM and activeMode or -1)
	end
	if ok and why == "push-near" then
		-- [SHy-LOTUS] t= <hero> check-in why=push-near pool= dist= mode=: at most every LOG_EVERY s per bot.
		if now >= (bot._lotusPushNearLogAt or -999) then
			bot._lotusPushNearLogAt = now + LotusBoard.LOG_EVERY
			print(
				string.format(
					"[SHy-LOTUS] t=%.0f %s check-in why=push-near pool=%s dist=%.0f mode=%s",
					now,
					(string.gsub(bot:GetUnitName() or "?", "npc_dota_hero_", "")),
					tostring(rec.side),
					pdist,
					tostring(okM and activeMode or -1)
				)
			)
		end
		return "push-near", ploc, rec
	end
	if ok then
		return "check", ploc, rec
	end
	return nil
end

local function LotusTripBlock(bot, loc, dist, foes, friends)
	if loc == nil then
		return nil
	end
	local ownTower = LivingT1(bot:GetAssignedLane())
	local poolTower, poolDist = nil, 99999
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local tower = LivingT1(lane)
		if tower ~= nil then
			local distance = GetUnitToLocationDistance(tower, loc)
			if distance < poolDist then
				poolTower, poolDist = tower, distance
			end
		end
	end
	local wave = CreepsPushingTower(ownTower) or CreepsPushingTower(poolTower)
	local heroesPool = HeroesNearLoc(loc, 1600)
	local heroesTower = 0
	if poolTower ~= nil then
		heroesTower = HeroesNearLoc(poolTower:GetLocation(), 1400)
	end
	local foesNear = #foes >= 1 or heroesPool >= 1 or heroesTower >= 1
	local holding = dist <= 800 and #friends >= math.max(#foes, heroesPool, 1)
	if wave and foesNear and not holding then
		if CreepsPushingTower(ownTower) then
			return "lane-push"
		end
		return "tower-push"
	end
	if heroesPool >= 1 and not (dist <= 800 and #friends >= heroesPool) then
		return "pool-foes"
	end
	return nil
end

-- Returns desire, location, kind ("lotus"|"wisdom"), eta. Desire 0 if none.
-- [SHy-LOTUS] probe: can a bot read how many lotuses a pool holds (or whether a shrine is
-- ready) when it is in vision? The count was never read because NumModifiers warns every think
-- while the pool is fogged; here it is only read with the pool's spot visible. One bot per team
-- logs each pool / shrine's modifiers with stack counts, at most once a minute and only when
-- they changed.
local probeSeen = {}
local function ProbeUnit(kind, unit)
	if unit == nil or unit:IsNull() or not IsLocationVisible(unit:GetLocation()) then
		return
	end
	local key = kind .. ":" .. string.format("%.0f,%.0f", unit:GetLocation().x, unit:GetLocation().y)
	local now = DotaTime()
	local prev = probeSeen[key]
	if prev ~= nil and now - prev.at < 60 then
		return
	end
	local okN, modifierCount = pcall(function()
		return unit:NumModifiers()
	end)
	local parts = {}
	if okN and type(modifierCount) == "number" then
		for i = 0, modifierCount - 1 do
			local okM, name = pcall(function()
				return unit:GetModifierName(i)
			end)
			local okS, stack = pcall(function()
				return unit:GetModifierStackCount(i)
			end)
			parts[#parts + 1] = string.format("%s/%s", okM and tostring(name) or "?", okS and tostring(stack) or "?")
		end
	end
	local sig = table.concat(parts, ",")
	if prev ~= nil and prev.sig == sig then
		prev.at = now
		return
	end
	probeSeen[key] = { at = now, sig = sig }
	pcall(
		print,
		string.format(
			"[SHy-LOTUS] t=%.0f probe %s %s team=%s mods=%s",
			now,
			kind,
			key,
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			#parts > 0 and sig or (okN and "none" or "unreadable")
		)
	)
end
local function ProbeObjectives(bot)
	local first = nil
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsBot() then
			first = member
			break
		end
	end
	if first ~= bot then
		return
	end
	for _, unit in ipairs(ScanUnits(cachedLotus, "npc_dota_lotus_pool")) do
		ProbeUnit("lotus", unit)
	end
	for _, unit in ipairs(ScanUnits(cachedWisdom, "npc_dota_xp_fountain")) do
		ProbeUnit("wisdom", unit)
	end
end
function MapObjectives.ConsiderObjectiveDesire(bot)
	-- The pool / shrine probe answered it (game 020): pools show no modifiers with lotuses in
	-- them, shrines only modifier_invulnerable, so neither can be read when passing by. Removed.
	-- Valve's own lotus / wisdom modes on trial (#456, Customize.LotusWisdom_Native_Trial): none of ours walks there.
	if require(GetScriptDirectory() .. "/lib/systems/objective_native").TrialOn() then
		if bot ~= nil then
			bot._lotusWhy = "native-trial"
		end
		return 0, nil, nil, nil
	end
	if bot == nil or not bot:IsAlive() or bot:IsIllusion() then
		if bot ~= nil then
			bot._lotusWhy = "dead"
		end
		return 0, nil, nil, nil
	end
	if MapObjectives.TeamInCrisis(bot) then
		bot._lotusWhy = "crisis"
		return 0, nil, nil, nil
	end
	local ok, Utils = pcall(require, GetScriptDirectory() .. "/lib/func_utils")
	if ok and Utils and Utils.IsDefending and Utils.IsDefending(bot) then
		bot._lotusWhy = "defending"
		return 0, nil, nil, nil
	end

	-- Wisdom: leave time scales with distance; linger ~8s after mark (3s channel).
	local wInterval = MapObjectives.WisdomInterval()
	local wisdomMark = math.floor(math.max(0, DotaTime()) / wInterval) * wInterval
	local wisdomClaimed = bot._wisdomClaimedMark ~= nil
		and bot._wisdomClaimedMark == wisdomMark
		and DotaTime() >= wisdomMark
	if not wisdomClaimed then
		local locs = MapObjectives.GetWisdomShrineLocations()
		local loc, dist = MapObjectives.PickWisdomForBot(bot, locs)
		local maxWalk = MapObjectives.MaxWalk(bot, true)
		local arrive = MapObjectives.ArriveEarlyForDistance(dist, bot)
		local inWisdom, etaW = MapObjectives.InMarkWindow(wInterval, arrive, 8)
		-- Only go when the walk fits the window (it closes 8s after the mark). Game 039, 21:00: Tusk said
		-- "Grabbing the XP shrine" from far away at 20:59, then gave up at 21:08 and went farming (#32).
		if inWisdom and loc ~= nil and type(etaW) == "number" then
			local travel = dist / math.max(250, bot:GetCurrentMovementSpeed())
			local markKey = math.floor(DotaTime() / wInterval + (etaW > 0 and 1 or 0))
			if travel > etaW + 8 then
				inWisdom = false
				if bot._wisdomSkipLogged ~= markKey then
					bot._wisdomSkipLogged = markKey
					pcall(
						print,
						string.format(
							"[SHy-WISDOM] t=%.0f %s skip why=cant-arrive dist=%d travel=%.0f eta=%.0f",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							dist,
							travel,
							etaW
						)
					)
				end
			elseif bot._wisdomGoLogged ~= markKey then
				bot._wisdomGoLogged = markKey
				pcall(
					print,
					string.format(
						"[SHy-WISDOM] t=%.0f %s go dist=%d travel=%.0f eta=%.0f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						dist,
						travel,
						etaW
					)
				)
			end
		end
		local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
		if
			inWisdom
			and loc ~= nil
			and dist <= maxWalk
			and hp >= 0.45
			and not (bot:WasRecentlyDamagedByAnyHero(3.0) and hp < 0.65)
			and not (MapObjectives.DangerousObjective(bot, loc, 1500) and dist > 700)
			and MapObjectives.IsBestAllyForLocation(bot, loc, MapObjectives.WisdomScore)
		then
			local desire = RemapValClamped(dist, maxWalk, 0, BOT_MODE_DESIRE_MODERATE, BOT_MODE_DESIRE_ABSOLUTE)
			-- Don't go hard until travel time is actually needed.
			if type(etaW) == "number" and etaW > arrive * 0.55 then
				desire = math.min(desire, BOT_MODE_DESIRE_LOW + 0.05)
			elseif type(etaW) == "number" and etaW <= 12 then
				desire = math.max(desire, BOT_MODE_DESIRE_HIGH + 0.05)
			end
			if type(etaW) == "number" and math.abs(etaW) <= 8 then
				desire = math.max(desire, BOT_MODE_DESIRE_VERYHIGH + 0.05)
			end
			bot._lotusWhy = "wisdom"
			return desire, loc, "wisdom", etaW
		end
	end

	-- Lotus: walk in before the mark. Leave once the pool is empty or a pluck never lands.
	-- The pool is empty until the first mark (3:00, 1:30 in turbo). Don't query it before the walk window.
	do
		local lInterval = MapObjectives.LotusInterval()
		local toNext = MapObjectives.SecondsToNextMark(lInterval)
		local sinceLast = lInterval - toNext
		local spawnOpen = DotaTime() >= lInterval - 1
		-- Walk window is short. A lotus that nobody took is still in the pool well after that.
		local nearSpawn = toNext <= 32 or (spawnOpen and sinceLast <= 45)
		-- Passing by (user call; game 031, 32:28: Techies passed 1304 from the right-side pool
		-- outside the spawn window and nobody looked in it). After the laning phase, a pool within
		-- 1000 with no enemy hero within 1600 of it, not checked by the team this spawn cycle, is
		-- worth a short detour at any time; the lotus count cannot be read, so a stand that finds
		-- nothing marks it checked for the team until the next spawn.
		-- Game 036, 33:00-33:30: the bottom lotus spawned while Radiant pushed the bottom lane, four
		-- heroes 3600-3900 from it and later within 1600; all logged why=outside, because the spawn
		-- window (nearSpawn, up to 45s after the mark) switched pass-by off while the 6s linger after
		-- the mark had already ended. Pass-by now also runs from 6s after the mark. A bot that needs
		-- it (under 50% HP or 35% mana: a lotus restores both) detours up to 2500 instead of 1000.
		local passBy = false
		local lotusLook = nil
		pcall(MapObjectives.LotusBoardWatch, bot)
		local needy = MapObjectives.LotusNeedy(bot)
		if spawnOpen and (not nearSpawn or toNext > 32 and sinceLast > 6) then
			local okLP, laningNow = pcall(function()
				return require(GetScriptDirectory() .. "/lib/func_utils").IsInLaningPhase()
			end)
			if okLP and not laningNow then
				local ploc, pdist = MapObjectives.PickClosestLocation(bot, (MapObjectives.GetLotusPoolLocations()))
				if
					ploc ~= nil
					and pdist <= (needy and 2500 or 1000)
					and HeroesNearLoc(ploc, 1600) == 0
					and not MapObjectives.LotusCheckedThisMark(ploc)
				then
					passBy = true
				end
			end
			-- The pushed-lane look and the check-in (#32; MapObjectives.LotusLook).
			if okLP and not passBy then
				local okLook, look = pcall(MapObjectives.LotusLook, bot, laningNow == true)
				lotusLook = okLook and look or nil
				passBy = lotusLook ~= nil
			end
		end
		if nearSpawn or passBy then
			local locs, units = MapObjectives.GetLotusPoolLocations()
			local loc, dist = MapObjectives.PickLotusForBot(bot, locs)
			if passBy then
				loc, dist = MapObjectives.PickClosestLocation(bot, locs)
			end
			local maxWalk = MapObjectives.MaxWalk(bot, true)
			local arrive = MapObjectives.ArriveEarlyForDistance(dist, bot)
			local inLotus, etaL = MapObjectives.InMarkWindow(lInterval, arrive, 6)
			local foes = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
			-- Game 044, 2:50: on a lotus contest Leshrac traded with Pudge from inside this mode (0.71, above
			-- retreat) and died at Radiant's top tower: the danger exit only came at 37% HP. Hit by a hero with an
			-- enemy hero near: the trip ends, and attack / retreat (kiting included) take the fight.
			local fightNow = #foes >= 1 and bot:WasRecentlyDamagedByAnyHero(1.5)
			-- Away from the pool, a fight ends the trip for 10s (game 048 38:58: Puck fought Phoenix on the way, the
			-- trip came back at 44% HP a few seconds later). Beside the pool a poke doesn't give up the lotus.
			if fightNow then
				bot._lotusFightUntil = DotaTime() + 10
			end
			fightNow = fightNow or type(dist) == "number" and dist > 800 and DotaTime() < (bot._lotusFightUntil or -999)
			local friends = bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}
			local beside = dist <= 800 and spawnOpen and sinceLast >= 0 and sinceLast <= 45
			local lostBeside = false
			if beside then
				local hpNow = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
				-- The forced desire beats retreat. Do not hold a losing fight on the pool.
				if hpNow < 0.5 and #foes > #friends + 1 then
					beside = false
					lostBeside = true
				end
			end
			if beside then
				inLotus = true
				etaL = -sinceLast
			end
			if passBy then
				inLotus = true
				etaL = -sinceLast
			end
			local count = MapObjectives.LotusCountNear(loc, units)
			local mark = math.floor(math.max(0, DotaTime()) / lInterval) * lInterval
			-- Enemy already took this spawn, or the pool has not stored one.
			if count == 0 and type(etaL) == "number" and etaL < -1.5 then
				inLotus = false
			end
			-- Count stays unknown, so a failed stand has to be enough to leave this mark.
			if bot._lotusSkipMark == mark and mark >= lInterval then
				inLotus = false
			end
			-- The 6s linger ends while he is still walking. A lotus still in the pool
			-- is worth the rest of the trip when no enemy is actually visible.
			-- Enemies are counted at the pool, not around the bot: his lane opponent is always within
			-- 1200 of him, so a laner who said "Taking lotus" turned back a second later (6:05).
			-- Near the bot only being outnumbered stops it.
			local foesAtPool = HeroesNearLoc(loc, 1200)
			-- The team board: enemy heroes at the pool (the give-up the check-in waits out; lotus_board.lua).
			if loc ~= nil then
				local LotusBoard = require(GetScriptDirectory() .. "/lib/systems/lotus_board")
				local nearPool = type(dist) == "number" and dist <= LotusBoard.SEEN_DIST
				LotusBoard.NoteSeen(GetTeam(), loc, DotaTime(), nearPool, HeroesNearLoc(loc, LotusBoard.FOES_DIST))
			end
			if
				count ~= nil
				and count > 0
				and spawnOpen
				and sinceLast >= 0
				and sinceLast <= 45
				and foesAtPool == 0
				and #foes <= #friends
				and bot._lotusSkipMark ~= mark
			then
				inLotus = true
				etaL = -sinceLast
			end
			local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
			local Item = require(GetScriptDirectory() .. "/lib/systems/item")
			local mainRoom = Item.GetEmptyNonBackpackInventoryAmount(bot) > 0
			local danger = loc ~= nil and MapObjectives.DangerousObjective(bot, loc, 1500)
			local tripBlock = LotusTripBlock(bot, loc, dist, foes, friends)
			-- The way there (#15 / #32, live game 179: Crystal Maiden walked past MudBot's wave and two heroes to contest
			-- this pool with our wave losing, and died): not under 60% HP, not when just hit by a hero, not past an enemy
			-- hero or across their side of our lane fight, not while our lane wave is losing. walk_safety.lua; logs
			-- [SHy-LOTUS] skip why=hp|hit|path-hero|path-front|wave.
			if tripBlock == nil and inLotus and not beside and (lotusLook ~= nil or not passBy) then
				local okW, walkBlock =
					pcall(require(GetScriptDirectory() .. "/lib/systems/walk_safety").LotusBlock, bot, loc, beside)
				if okW and walkBlock ~= nil then
					tripBlock = walkBlock
					-- A push-near walk stopped by its walk checks holds the pool for everyone (LotusBoard.PushNearGiveUp,
					-- game 189 top pool t=1734-1760).
					if lotusLook == "push-near" then
						local LotusBoard = require(GetScriptDirectory() .. "/lib/systems/lotus_board")
						LotusBoard.PushNearGiveUp(LotusBoard.Get(GetTeam(), loc), DotaTime())
					end
				end
			end
			local contester = loc ~= nil and MapObjectives.IsLotusContester(bot, loc)
			if contester then
				-- A pushed lane does not hold the contester back; enemies at the pool only do when
				-- they outnumber him and the allies with him (his lane partner).
				-- The walk check (walk_safety.LotusBlock) was skipped for these blocks: it runs once they are lifted
				-- (live game 185, 6:00: Crystal Maiden contested the spawn alone while Mars and Lion came in fog).
				local WalkSafety = require(GetScriptDirectory() .. "/lib/systems/walk_safety")
				if tripBlock == "lane-push" or tripBlock == "tower-push" then
					tripBlock = WalkSafety.ContesterBlock(bot, loc, beside, passBy)
				elseif tripBlock == "pool-foes" then
					local withHim = #(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {})
					if HeroesNearLoc(loc, 1600) <= math.max(1, withHim) then
						tripBlock = WalkSafety.ContesterBlock(bot, loc, beside, passBy)
					end
				end
			end
			if tripBlock ~= nil then
				beside = false
				inLotus = false
			end
			local function note(why)
				-- [SHy-LOTUS] reason line when this bot's lotus decision flips between going (pass-by,
				-- beside, contest, walk) and not going; the "not going" line carries the reason. Game 037
				-- printed every reason change (723 flips, Meepo bodies 153), so now only the flip, and
				-- Meepo clones stay quiet. (mode_lotus_pool_generic.lua never runs: no such bot mode.)
				local going = why == "pass-by"
					or why == "pushed-look"
					or why == "check"
					or why == "push-near"
					or why == "beside"
					or why == "contest"
					or why == "walk"
				if going ~= (bot._lotusGoingLogged == true) then
					bot._lotusGoingLogged = going
				else
					going = nil
				end
				if going ~= nil and not IsMeepoCloneBot(bot) then
					pcall(
						print,
						string.format(
							"[SHy-LOTUS] t=%.0f %s why=%s pool=%s dist=%s foes=%d friends=%d poolFoes=%d hp=%.2f since=%.0f toNext=%.0f",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							why,
							loc ~= nil and string.format("%.0f,%.0f", loc.x, loc.y) or "-",
							type(dist) == "number" and string.format("%.0f", dist) or "?",
							#foes,
							#friends,
							loc ~= nil and HeroesNearLoc(loc, 1600) or -1,
							bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
							sinceLast,
							toNext
						)
					)
				end
				bot._lotusWhy = why
				bot._lotusDist = dist
				bot._lotusDbg = {
					why = why,
					dist = dist,
					eta = etaL,
					beside = beside and 1 or 0,
					lost = lostBeside and 1 or 0,
					inwin = inLotus and 1 or 0,
					count = count,
					room = mainRoom and 1 or 0,
					hp = hp,
					walk = maxWalk,
					skip = bot._lotusSkipMark or 0,
					pools = units and #units or 0,
					foes = #foes,
					friends = #friends,
					arrive = arrive,
					toNext = toNext,
					since = sinceLast,
					danger = danger and 1 or 0,
				}
			end
			local failWhy = "blocked"
			if tripBlock ~= nil then
				failWhy = tripBlock
			elseif not inLotus then
				if count == 0 and type(etaL) == "number" and etaL < -1.5 then
					failWhy = "empty"
				elseif bot._lotusSkipMark == mark and mark >= lInterval then
					failWhy = "skip"
				else
					failWhy = "outside"
				end
			elseif not mainRoom then
				failWhy = "room"
				-- Full main inventory (user call): only a bot that needs it (under 50% HP, above the 28%
				-- floor, or under 35% mana: game 036, Slark near empty) makes room (cheapest main item to
				-- the backpack) and takes the trip; otherwise the lotus is skipped and nothing is moved.
				if loc ~= nil and dist <= maxWalk and hp >= 0.28 and needy then
					local okR, made = pcall(MapObjectives.EnsureInventorySlot, bot)
					local logNow = DotaTime() >= (bot._lotusRoomLogAt or -999)
					if logNow then
						bot._lotusRoomLogAt = DotaTime() + 5
					end
					pcall(
						logNow and print or function() end,
						string.format(
							"[SHy-LOTUS] t=%.0f %s make-room ok=%s hp=%.2f mp=%.2f",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							tostring(okR and made),
							hp,
							bot:GetMana() / math.max(1, bot:GetMaxMana())
						)
					)
				end
			elseif loc == nil then
				failWhy = "no-pool"
			elseif dist > maxWalk then
				failWhy = "too-far"
			elseif hp < 0.28 then
				failWhy = "low-hp"
			elseif danger and dist > 700 then
				failWhy = "danger"
			elseif fightNow then
				failWhy = "fight"
			elseif not beside then
				failWhy = "not-best"
			end
			if
				inLotus
				and mainRoom
				and loc ~= nil
				and dist <= maxWalk
				and hp >= 0.28
				and not (danger and dist > 700)
				and not fightNow
				and (
					beside
					or contester
					-- The push-near pick is the team's one hero for it (LotusBoard.PushNearPick, the claim).
					or lotusLook == "push-near"
					or MapObjectives.IsBestAllyForLocation(bot, loc, MapObjectives.LotusScore, true)
				)
			then
				if lotusLook == "pushed-look" then
					-- The support's pull waits while this is fresh (lane_pull.lua X.Task, [SHy-PULL] skip why=lotus-first).
					bot._lotusPushedLookAt = DotaTime()
				end
				if lotusLook ~= nil then
					-- One hero per pool (lotus_board.lua Claim), renewed every think of the walk.
					local LotusBoard = require(GetScriptDirectory() .. "/lib/systems/lotus_board")
					LotusBoard.Claim(LotusBoard.Get(GetTeam(), loc), bot:GetPlayerID(), DotaTime())
					-- A check-in yields to anything with a reason (CHECK_DESIRE).
					if lotusLook == "check" then
						note("check")
						return LotusBoard.CHECK_DESIRE, loc, "lotus", etaL
					end
					-- Live game 188: the push-near pick has to beat the push it is part of (0.61-0.95 at 12:45), and
					-- gives the lane back after the take (the look ends once the pool is checked).
					if lotusLook == "push-near" then
						note("push-near")
						return math.min(0.97, (bot._lotusPushDesire or LotusBoard.CHECK_DESIRE) + 0.05),
							loc,
							"lotus",
							etaL
					end
				end
				note(
					lotusLook or (passBy and "pass-by" or (beside and "beside" or (contester and "contest" or "walk")))
				)
				local desire = RemapValClamped(dist, maxWalk, 0, BOT_MODE_DESIRE_MODERATE, BOT_MODE_DESIRE_ABSOLUTE)
				if beside then
					-- Has to beat laning and a nearby fight, or Think never runs and they never say it.
					desire = BOT_MODE_DESIRE_ABSOLUTE + 0.05
				elseif type(etaL) == "number" and etaL > arrive * 0.55 then
					desire = math.min(desire, BOT_MODE_DESIRE_LOW + 0.05)
				elseif type(etaL) == "number" and etaL <= 12 then
					desire = math.max(desire, BOT_MODE_DESIRE_HIGH + 0.05)
				end
				if not beside and type(etaL) == "number" and math.abs(etaL) <= 8 then
					desire = math.max(desire, BOT_MODE_DESIRE_VERYHIGH + 0.05)
				end
				if count ~= nil and count > 0 and #foes == 0 and hp >= 0.45 and not danger then
					desire = BOT_MODE_DESIRE_ABSOLUTE + 0.02
				end
				-- A pass-by detour beats farming or pushing, not a fight or a retreat.
				if passBy then
					desire = math.min(desire, 0.7)
				end
				return desire, loc, "lotus", etaL
			end
			note(failWhy)
		else
			bot._lotusWhy = "not-window"
			bot._lotusDist = nil
		end
	end

	return 0, nil, nil, nil
end

local function AnnounceObjective(bot, kind)
	if bot == nil or kind == nil then
		return
	end
	local now = DotaTime()
	if bot._mapObjChatKind == kind and bot._mapObjChatAt ~= nil and now - bot._mapObjChatAt < 20 then
		return
	end
	bot._mapObjChatKind = kind
	bot._mapObjChatAt = now
	local key = kind == "wisdom" and "say_take_wisdom" or "say_take_lotus"
	local fallback = kind == "wisdom" and "Taking wisdom shrine." or "Taking lotus."
	local msg = fallback
	local ok, loc = pcall(require, GetScriptDirectory() .. "/lib/systems/localization")
	if ok and loc and loc.Get then
		local lines = loc.Get(key)
		if type(lines) == "table" and #lines > 0 then
			msg = lines[RandomInt(1, #lines)]
		elseif type(lines) == "string" then
			msg = lines
		end
	end
	-- Team chat, only with `!chatty`.
	require(GetScriptDirectory() .. "/lib/systems/chat_rules").SayDecision(bot, msg, key)
end

-- Cover the gather/pluck ring. kind: "lotus" | "wisdom"
-- An attack or a spell inside the ring does not cancel either one.
-- Wisdom fails only when an enemy hero is standing on the shrine.
function MapObjectives.ThinkObjective(bot, loc, kind)
	if bot == nil or loc == nil then
		return false
	end
	-- Lotus grants only from the middle of the pool. 340 stops them on the bank.
	local gather = kind == "wisdom" and 280 or 140
	local dist = GetUnitToLocationDistance(bot, loc)
	-- Say it near the objective only (game 048 38:58: Puck said "Taking lotus" by the Dire bottom T2, far away).
	if dist <= 1500 then
		AnnounceObjective(bot, kind)
	end
	local enemies = bot:GetNearbyHeroes(1000, true, BOT_MODE_NONE) or {}
	local allies = bot:GetNearbyHeroes(1000, false, BOT_MODE_NONE) or {}

	if kind == "wisdom" then
		local onShrine = EnemyOnPoint(bot, loc, gather)
		if dist > gather then
			bot._wisdomStandSince = nil
			bot._wisdomXpAtStand = nil
			-- Nearby heroes do not matter. Only a hero already on the shrine, and only when we are outnumbered.
			if onShrine ~= nil and #enemies > #allies then
				return true
			end
			bot:Action_MoveToLocation(loc)
			return true
		end
		if onShrine ~= nil then
			bot._wisdomStandSince = nil
			bot._wisdomXpAtStand = nil
			if not bot:IsCastingAbility() and not bot:IsChanneling() then
				local range = bot:GetAttackRange() + 80
				if GetUnitToUnitDistance(bot, onShrine) <= range then
					if bot:GetAttackTarget() ~= onShrine then
						bot:Action_AttackUnit(onShrine, true)
					end
				else
					bot:Action_MoveToLocation(onShrine:GetLocation())
				end
			end
			return true
		end
		-- 280 only says "near the shrine". The real capture area is smaller: at 14:00 Techies
		-- stood ~280 out "covering" it and got nothing. Walk onto the centre before covering.
		if dist > 100 then
			bot._wisdomStandSince = nil
			bot._wisdomXpAtStand = nil
			if not bot:IsCastingAbility() and not bot:IsChanneling() then
				bot:Action_MoveToLocation(loc)
			end
			return true
		end
		local now = DotaTime()
		local xp = bot.GetCurrentXP and bot:GetCurrentXP() or nil
		if bot._wisdomStandSince == nil then
			bot._wisdomStandSince = now
			bot._wisdomXpAtStand = xp
		else
			local gotXp = xp ~= nil and bot._wisdomXpAtStand ~= nil and xp > bot._wisdomXpAtStand
			local covered = now - bot._wisdomStandSince >= 3.5
			local interval = MapObjectives.WisdomInterval()
			local mark = math.floor(math.max(0, now) / interval) * interval
			if mark >= interval and now >= mark and (gotXp or covered) then
				bot._wisdomClaimedMark = mark
				bot._wisdomStandSince = nil
				bot._wisdomXpAtStand = nil
			end
		end
		-- Covering the shrine is enough. An attack or a spell does not cancel it.
		return true
	end

	-- Step into the pool before fighting. Stopping on the lip never grants the lotus.
	if kind == "lotus" and dist > gather and dist <= 700 then
		bot._lotusHaveAt = nil
		bot:Action_MoveToLocation(loc)
		MarkLotusDo(bot, "move-lip")
		return true
	end

	-- Outnumbered on the way: walk back instead of standing still (it returned with no order, game 044 review).
	if #enemies > 0 and #enemies > #allies and dist > gather then
		MarkLotusDo(bot, "outnumbered")
		local fountain = GetShopLocation(GetTeam(), SHOP_HOME)
		if fountain ~= nil then
			bot:Action_MoveToLocation(fountain)
		end
		return true
	end
	-- No hero fights from this mode (game 048 38:58: it attacked Phoenix 1v1 on the way). A hit ends the trip
	-- (fightNow) and the attack / retreat modes take the fight.
	if dist > gather then
		bot._lotusHaveAt = nil
		bot:Action_MoveToLocation(loc)
		MarkLotusDo(bot, "move")
		return true
	end
	if kind == "lotus" then
		local Item = require(GetScriptDirectory() .. "/lib/systems/item")
		-- A full main inventory puts the lotus in the backpack, where it sits unused.
		if Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0 then
			local interval = MapObjectives.LotusInterval()
			bot._lotusSkipMark = math.floor(math.max(0, DotaTime()) / interval) * interval
			bot._lotusSkipPool = loc
			MarkLotusDo(bot, "full")
			return false
		end
		local _, units = MapObjectives.GetLotusPoolLocations()
		local count = MapObjectives.LotusCountNear(loc, units)
		if count == 0 and MapObjectives.LotusSpawnOpen() then
			local interval = MapObjectives.LotusInterval()
			bot._lotusSkipMark = math.floor(math.max(0, DotaTime()) / interval) * interval
			bot._lotusSkipPool = loc
			MarkLotusDo(bot, "empty")
			return false
		end
		if MapObjectives.LotusSpawnOpen() or (count ~= nil and count > 0) then
			if MapObjectives.LotusPluckStalled(bot, EnemyInLotusRing(bot, loc)) then
				local interval = MapObjectives.LotusInterval()
				bot._lotusSkipMark = math.floor(math.max(0, DotaTime()) / interval) * interval
				bot._lotusSkipPool = loc
				MarkLotusDo(bot, "stalled")
				return false
			end
		end
		ActInsideLotus(bot, loc)
		return true
	end
	return false
end

return MapObjectives
