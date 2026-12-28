-- Shared timing/discovery for lotus pools and wisdom shrines.
local MapObjectives = {}

local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local RuneRules = require(GetScriptDirectory() .. "/lib/systems/rune_rules")

local cachedLotus = { at = -999, units = {} }
local cachedWisdom = { at = -999, units = {} }
-- Team record per lotus pool (RuneRules.LotusNoteEmptied): [team] = { top = rec, bot = rec }. One Lua state runs a
-- team's five bots, so every bot of the team reads the same table (as push.lua's per-team tables).
local lotusTeamPools = {}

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
				local cost = GetItemCost(name) or 0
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

-- The bot's Healing Lotuses as { name, charges } (main slots, backpack, stash), and their value in Healing Lotuses
-- (RuneRules.LotusValue: a pickup that merges three into a Great still raises it).
local function LotusItems(bot)
	local items = {}
	for slot = 0, 16 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and item.GetName ~= nil then
			local name = item:GetName()
			if RuneRules.LOTUS_TIER[name] ~= nil then
				local charges = 1
				if item.GetCurrentCharges ~= nil then
					local currentCharges = item:GetCurrentCharges()
					if type(currentCharges) == "number" and currentCharges > charges then
						charges = currentCharges
					end
				end
				items[#items + 1] = { name = name, charges = charges }
			end
		end
	end
	return items
end
local function LotusValueOf(bot)
	return RuneRules.LotusValue(LotusItems(bot))
end
-- "great_famango:1,famango:2" for the stand lines ("-" with none).
local function LotusItemsText(bot)
	local parts = {}
	for _, item in ipairs(LotusItems(bot)) do
		parts[#parts + 1] = string.gsub(item.name, "^item_", "") .. ":" .. item.charges
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

-- The bot's Healing Lotus charges (main slots, backpack, stash): objective_native.lua reads them before and after a
-- Valve lotus visit (#456). Summed from LotusItems (the lotus tiers of RuneRules.LOTUS_TIER); the merge of main left the
-- export pointing at the removed LotusCharges local (nil).
function MapObjectives.LotusCharges(bot)
	local total = 0
	for _, item in ipairs(LotusItems(bot)) do
		total = total + item.charges
	end
	return total
end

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

-- The team's record of the pool at loc (RuneRules.LotusNoteEmptied), or nil.
function MapObjectives.LotusPoolRecord(loc)
	local side = RuneRules.LotusPoolSide(loc)
	local records = lotusTeamPools[GetTeam()]
	if side == nil or records == nil then
		return nil
	end
	return records[side]
end
-- Records the pool at loc as left empty by this team at the last spawn mark (a take whose pickups stopped: by = hero;
-- a stand that found nothing: by = nil).
function MapObjectives.NoteLotusEmptied(loc, taken, by)
	local team = GetTeam()
	lotusTeamPools[team] = lotusTeamPools[team] or {}
	local interval = MapObjectives.LotusInterval()
	local mark = math.floor(math.max(0, DotaTime()) / interval) * interval
	return RuneRules.LotusNoteEmptied(lotusTeamPools[team], loc, mark, taken, by, DotaTime())
end
-- [SHy-LOTUS] skip why=ally-took: an ally's take emptied the pool for this spawn, so the trip is dropped. Once per bot
-- and record.
local function NoteLotusAllyTook(bot, loc, record, key)
	if bot._lotusAllyTookLog == record or IsMeepoCloneBot(bot) then
		return
	end
	bot._lotusAllyTookLog = record
	pcall(
		print,
		string.format(
			"[SHy-LOTUS] t=%.1f %s skip why=ally-took pool=%.0f,%.0f by=%s at=%.1f taken=%d spawn=%d stock=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			loc.x,
			loc.y,
			tostring(record.by),
			record.at or -1,
			record.taken or 0,
			key,
			RuneRules.LotusStock(record, key, MapObjectives.LotusInterval())
		)
	)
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
-- Fight from a stand (#32, maintainer 2026-11-23: "make sure bots still hit creeps/hero when covering shrine/lotus but
-- maintain in the area"): attack an enemy hero, else an enemy lane creep, within attack range of where the bot stands,
-- so it hits without walking. A bot pushed or drawn past standDist from the centre walks back first (the callers' move
-- branches do that on their next think). Neutrals are left alone (no camp aggro from the stand). Returns true when it
-- gave an attack order. [SHy-WISDOM] / [SHy-LOTUS] stand-fight target= on a new target.
function MapObjectives.StandFight(bot, loc, standDist, kind)
	if bot:IsCastingAbility() or bot:IsChanneling() or GetUnitToLocationDistance(bot, loc) > standDist then
		return false
	end
	local range = bot:GetAttackRange() + 50
	local target = nil
	for _, hero in ipairs(bot:GetNearbyHeroes(math.min(range, 1600), true, BOT_MODE_NONE) or {}) do
		if hero ~= nil and hero:IsAlive() and GetUnitToUnitDistance(bot, hero) <= range then
			target = hero
			break
		end
	end
	if target == nil then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(range, 1600), true) or {}) do
			if creep ~= nil and creep:IsAlive() and GetUnitToUnitDistance(bot, creep) <= range then
				target = creep
				break
			end
		end
	end
	if target == nil then
		return false
	end
	if bot:GetAttackTarget() ~= target then
		bot:Action_AttackUnit(target, true)
	end
	if bot._standFightTarget ~= target then
		bot._standFightTarget = target
		pcall(
			print,
			string.format(
				"[SHy-%s] t=%.0f %s stand-fight target=%s dist=%d center=%d",
				kind == "wisdom" and "WISDOM" or "LOTUS",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				GetUnitToUnitDistance(bot, target),
				GetUnitToLocationDistance(bot, loc)
			)
		)
	end
	return true
end
-- Fight creeps on the walk to the shrine / pool (#32, game 122 27:58-28:10: Templar Assassin walked through a wave at
-- our bottom high ground to the shrine, hit by creeps on the way). RuneRules.PathFightPick decides: clear 3+ enemy lane
-- creeps on our half between the bot and the objective, else hit a creep that attacks the bot; only with no enemy hero
-- within 1200 and no enemy tower near. The fight comes before the objective (maintainer, 2026-12-07: "prioritize fight
-- over taking shrine. it's just another side objective. dying when taking shrine is not good"): a fight that costs the
-- window keeps the trip until it ends, and then the trip gives up (`give-up why=fight`, ConsiderObjectiveDesireRaw)
-- instead of walking on late. A bot losing to the creeps on it (RuneRules.PathFightLosing) marks _pathFightLosingAt:
-- the trip ends (`give-up why=hp`, the lotus `why=low-hp`) and retreat or the other modes take over.
-- A single hit in passing is the last-hit overlay's (#393). While this owns an attack, bot._standFightTarget is the creep
-- and bot._pathFightAt the time, so the overlay's walk-hit leaves that frame alone. Returns true when it gave the attack
-- order (or, losing, when the trip is about to end: no walk-on for that think).
-- [SHy-WISDOM] / [SHy-LOTUS] path-fight target= why=clear|hit-me creeps= late= slack= cost= misses= on a new target;
-- path-fight-skip why=foes|tower|losing|hp while a creep hits the bot (on a change of reason at least 1s apart, else
-- every 5s).
function MapObjectives.PathFight(bot, loc, kind, dist)
	local function stop()
		bot._pathFightTarget = nil
		return false
	end
	if bot:IsCastingAbility() or bot:IsChanneling() then
		return stop()
	end
	local laneCreeps = bot:GetNearbyLaneCreeps(RuneRules.PATH_FIGHT_CREEP_RADIUS, true) or {}
	if #laneCreeps == 0 then
		return stop()
	end
	local now = DotaTime()
	local stash = bot._mapObjEta
	local eta = nil
	if stash ~= nil and stash.kind == kind and now - stash.at <= 1 then
		eta = stash.eta - (now - stash.at)
	end
	local travel = (dist or GetUnitToLocationDistance(bot, loc)) / math.max(250, bot:GetCurrentMovementSpeed())
	local foes = 0
	for _, hero in ipairs(bot:GetNearbyHeroes(RuneRules.PATH_FIGHT_HERO_RADIUS, true, BOT_MODE_NONE) or {}) do
		if hero ~= nil and hero:IsAlive() and not hero:IsIllusion() then
			foes = foes + 1
		end
	end
	local pos = bot:GetLocation()
	if pos == nil or loc == nil then
		return stop()
	end
	local ourAncient = GetAncient(GetTeam())
	local theirAncient = GetAncient(GetOpposingTeam())
	local units, creeps, prev = {}, {}, nil
	local incoming, hitting = 0, 0
	for _, creep in ipairs(laneCreeps) do
		-- A creep handle can be gone (IsNull) or alive with no location: game 129, 6:03, Winter Wyvern's RUNE_Think
		-- crashed on `cpos` (a nil value) here. Such a creep is skipped.
		local cpos = creep ~= nil and not creep:IsNull() and creep:IsAlive() and creep:GetLocation() or nil
		if cpos ~= nil then
			local toPath, ahead = RuneRules.PathPlace(pos.x, pos.y, loc.x, loc.y, cpos.x, cpos.y)
			local home = ourAncient ~= nil
				and theirAncient ~= nil
				and GetUnitToUnitDistance(creep, ourAncient) < GetUnitToUnitDistance(creep, theirAncient)
			local onMe = creep:GetAttackTarget() == bot
			if onMe then
				hitting = hitting + 1
				incoming = incoming + creep:GetAttackDamage() / math.max(0.2, creep:GetSecondsPerAttack())
			end
			units[#units + 1] = creep
			creeps[#creeps + 1] = {
				hp = creep:GetHealth(),
				toMe = GetUnitToUnitDistance(bot, creep),
				toPath = toPath,
				ahead = ahead,
				onMe = onMe,
				home = home,
			}
			if creep == bot._pathFightTarget then
				prev = #creeps
			end
		end
	end
	local s = {
		foes = foes,
		enemyTower = #(bot:GetNearbyTowers(1000, true) or {}) > 0,
		hpNow = bot:GetHealth(),
		maxHp = bot:GetMaxHealth(),
		incoming = incoming,
		slack = RuneRules.PathFightSlack(kind, eta, travel),
		dps = bot:GetAttackDamage() / math.max(0.2, bot:GetSecondsPerAttack()),
		range = bot:GetAttackRange(),
		speed = bot:GetCurrentMovementSpeed(),
		prev = prev,
		creeps = creeps,
	}
	local hp = s.hpNow / math.max(1, s.maxHp)
	local index, why, cost, misses = RuneRules.PathFightPick(s)
	local tag = kind == "wisdom" and "WISDOM" or "LOTUS"
	local hero = (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
	-- Seconds since the mark (negative before it); a lotus trip past its walk window reads the eta to the next spawn.
	local late = type(eta) == "number" and -eta or 0
	if kind == "lotus" and type(eta) == "number" and eta > RuneRules.LOTUS_PATH_EARLY then
		late = MapObjectives.LotusInterval() - eta
	end
	if index == nil then
		local lastSkip = bot._pathFightSkipAt or -999
		if
			why ~= "none"
			and hitting > 0
			and (why ~= bot._pathFightSkipWhy and now >= lastSkip + 1 or now >= lastSkip + 5)
		then
			bot._pathFightSkipWhy = why
			bot._pathFightSkipAt = now
			pcall(
				print,
				string.format(
					"[SHy-%s] t=%.0f %s path-fight-skip why=%s hitting=%d incoming=%.0f creeps=%d foes=%d late=%.0f hp=%.2f",
					tag,
					now,
					hero,
					why,
					hitting,
					incoming,
					#creeps,
					foes,
					late,
					hp
				)
			)
		end
		if why == "losing" then
			-- The trip ends on the next desire (give-up why=hp): no walk-on into the creeps meanwhile.
			bot._pathFightLosingAt = now
			bot._pathFightLosingKind = kind
			stop()
			return true
		end
		return stop()
	end
	local target = units[index]
	if bot:GetAttackTarget() ~= target then
		bot:Action_AttackUnit(target, true)
	end
	bot._standFightTarget = target
	bot._pathFightAt = now
	bot._pathFightKind = kind
	if bot._pathFightTarget ~= target then
		bot._pathFightTarget = target
		pcall(
			print,
			string.format(
				"[SHy-%s] t=%.0f %s path-fight target=%s why=%s creeps=%d late=%.0f slack=%.1f cost=%.1f misses=%s dist=%d hp=%.2f",
				tag,
				now,
				hero,
				target:GetUnitName(),
				why,
				#creeps,
				late,
				s.slack or -99,
				cost or 0,
				misses and "yes" or "no",
				GetUnitToUnitDistance(bot, target),
				hp
			)
		)
	end
	return true
end
-- [SHy-LOTUS] hold-act: the bot attacked or cast while holding the pool (#32, maintainer 2026-11-23: "make sure they can
-- still cast ability/attack creep or hero in the area"). At most every 3s per bot.
local function NoteHoldAct(bot, loc, act, what)
	local now = DotaTime()
	if now < (bot._lotusActLogAt or -999) or IsMeepoCloneBot(bot) then
		return
	end
	bot._lotusActLogAt = now + 3
	local stand = bot._lotusStand
	pcall(
		print,
		string.format(
			"[SHy-LOTUS] t=%.0f %s hold-act act=%s what=%s center=%d stood=%.1f hp=%.2f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			act,
			tostring(what),
			GetUnitToLocationDistance(bot, loc),
			stand ~= nil and stand.stood or 0,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth())
		)
	)
end
local function ActiveAbilityName(bot)
	local ok, name = pcall(function()
		local ability = bot:GetCurrentActiveAbility()
		return ability ~= nil and ability:GetName() or nil
	end)
	return ok and name or "?"
end
-- Hold the pool area (RuneRules.LOTUS_AREA): a spell in progress is never cut by a move order; an enemy hero, else an
-- enemy lane creep, within attack range of where the bot stands is attacked from the spot. inner: within the pluck
-- ring (140), where the bot otherwise stands still; between the ring and the area edge it steps back in.
local function ActInsideLotus(bot, loc, inner)
	if bot:IsCastingAbility() or bot:IsChanneling() then
		MarkLotusDo(bot, "channel")
		NoteHoldAct(bot, loc, "cast", ActiveAbilityName(bot))
		return
	end
	local action = bot:GetCurrentActionType()
	if action == BOT_ACTION_TYPE_USE_ABILITY then
		MarkLotusDo(bot, "ability")
		NoteHoldAct(bot, loc, "cast", ActiveAbilityName(bot))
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
			NoteHoldAct(bot, loc, "attack", (string.gsub(hero:GetUnitName(), "npc_dota_hero_", "")))
			return
		end
	end
	-- Lane creeps in range too (an enemy hero first, above): fight from inside the pool area, not after a target.
	if MapObjectives.StandFight(bot, loc, RuneRules.LOTUS_AREA, "lotus") then
		MarkLotusDo(bot, "hit")
		local target = bot:GetAttackTarget()
		NoteHoldAct(bot, loc, "attack", target ~= nil and target:GetUnitName() or "?")
		return
	end
	if not inner then
		-- Nothing to hit: back into the pluck ring.
		bot:Action_MoveToLocation(loc)
		MarkLotusDo(bot, "move-in")
		return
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

-- What RuneRules.LotusRouteBlock needs to know about the way to the pool at loc (#32, game 095): whether the pool is on
-- the enemy side (nearer their Ancient), whether our side holds it (an allied hero or creep within LOTUS_SIDE_RADIUS,
-- read only for a far enemy-side pool), and the enemy heroes seen in the last second within LOTUS_PATH_RADIUS of the
-- line from the bot to the pool.
local function LotusRouteState(bot, loc, dist)
	local state = { enemyHalf = false, sideOurs = false, pathFoes = 0 }
	if loc == nil then
		return state
	end
	local ownAncient, enemyAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
	if ownAncient ~= nil and enemyAncient ~= nil then
		local own = ownAncient:GetLocation()
		local enemy = enemyAncient:GetLocation()
		local ownSq = (loc.x - own.x) ^ 2 + (loc.y - own.y) ^ 2
		local enemySq = (loc.x - enemy.x) ^ 2 + (loc.y - enemy.y) ^ 2
		state.enemyHalf = enemySq < ownSq
	end
	local sideSq = RuneRules.LOTUS_SIDE_RADIUS * RuneRules.LOTUS_SIDE_RADIUS
	if state.enemyHalf and type(dist) == "number" and dist > RuneRules.LOTUS_FAR_ENEMY_HALF then
		for i = 1, #GetTeamPlayers(GetTeam()) do
			local member = GetTeamMember(i)
			if member ~= nil and member ~= bot and member:IsAlive() then
				local at = member:GetLocation()
				if (at.x - loc.x) ^ 2 + (at.y - loc.y) ^ 2 <= sideSq then
					state.sideOurs = true
					break
				end
			end
		end
		if not state.sideOurs then
			for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
				if creep ~= nil and creep:IsAlive() then
					local at = creep:GetLocation()
					if (at.x - loc.x) ^ 2 + (at.y - loc.y) ^ 2 <= sideSq then
						state.sideOurs = true
						break
					end
				end
			end
		end
	end
	-- Distance from each enemy hero to the segment bot -> pool.
	local from = bot:GetLocation()
	local ax, ay = loc.x - from.x, loc.y - from.y
	local lenSq = math.max(1, ax * ax + ay * ay)
	local pathSq = RuneRules.LOTUS_PATH_RADIUS * RuneRules.LOTUS_PATH_RADIUS
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info and info[1]
			if seen ~= nil and seen.location ~= nil and seen.time_since_seen ~= nil and seen.time_since_seen <= 1.0 then
				local px, py = seen.location.x - from.x, seen.location.y - from.y
				local along = math.max(0, math.min(1, (px * ax + py * ay) / lenSq))
				local dx, dy = px - ax * along, py - ay * along
				if dx * dx + dy * dy <= pathSq then
					state.pathFoes = state.pathFoes + 1
				end
			end
		end
	end
	return state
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

-- Retreat's desire from its last think (mode_retreat_generic.lua publishes bot._retreatFinalDesire), or nil.
local function RetreatDesireNow(bot)
	local last = bot._retreatFinalDesire
	if last == nil or last.t == nil or DotaTime() - last.t > 1 then
		return nil
	end
	return last.d
end

-- [SHy-LOTUS] hold-yield / hold-resume: the pool hold paused for retreat, and back (at most every 2s per bot and kind).
function MapObjectives.NoteLotusYield(bot, what, retreatDesire, dist, stand)
	local key = what == "hold-yield" and "_lotusYieldLogAt" or "_lotusResumeLogAt"
	local now = DotaTime()
	if now < (bot[key] or -999) or IsMeepoCloneBot(bot) then
		return
	end
	bot[key] = now + 2
	pcall(
		print,
		string.format(
			"[SHy-LOTUS] t=%.1f %s %s why=retreat retreat=%.2f hp=%.2f dist=%d stood=%.1f held=%.1f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			what,
			retreatDesire or -1,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			dist or -1,
			stand ~= nil and stand.stood or 0,
			stand ~= nil and RuneRules.LotusHeld(stand, now) or 0
		)
	)
end
-- [SHy-LOTUS] stand-end why=retreat: the spawn closed (end=window | cap) or the bot was pushed beyond LOTUS_RESUME_DIST
-- (end=far) while the hold was paused for retreat or after it came back from the pause. The spawn
-- is skipped, but not "checked" for the team (LotusCheckedThisMark): nobody saw whether the lotus is there.
function MapObjectives.LotusStandEnd(bot, ending, retreatDesire, mark)
	bot._lotusSkipMark = mark
	bot._lotusSkipPool = nil
	local stand = bot._lotusStand
	if stand ~= nil and stand.mark ~= mark then
		stand = nil
	end
	local now = DotaTime()
	pcall(
		print,
		string.format(
			"[SHy-LOTUS] t=%.1f %s stand-end why=retreat end=%s retreat=%.2f hp=%.2f stood=%.1f held=%.1f late=%.1f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			ending,
			retreatDesire or RetreatDesireNow(bot) or -1,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			stand ~= nil and stand.stood or 0,
			stand ~= nil and RuneRules.LotusHeld(stand, now) or 0,
			now - mark
		)
	)
end

-- [SHy-LOTUS] stand-end why=left: the bot walked off its stand without a result (RuneRules.LotusStandLeft, #32 games 239
-- and 241). The stand and the take state of its spawn go, so a later visit in the same spawn starts a new stand instead
-- of reading this one's arrival (`held=85.6`). end=cap: it had stood its whole cap while near (the spawn is skipped, as the
-- stand's own cap result would do); end=open: a later visit may come. stayed= seconds from the arrival to the last time a
-- check saw it within the pool area, away= seconds since then. Once per stand (it is dropped). Runs from the lotus desire
-- and before a stand is reused.
function MapObjectives.LotusStandLeftCheck(bot)
	local stand = bot ~= nil and bot._lotusStand or nil
	-- Nothing to leave (no arrival, or its own gone / cap result: RuneRules.LotusStandLeft), so no distance read.
	if
		stand == nil
		or stand.pool == nil
		or stand.arrivedAt == nil
		or stand.result == "gone"
		or stand.result == "cap"
		or bot._lotusSkipMark == stand.mark
	then
		return false
	end
	local now = DotaTime()
	local dist = bot:IsAlive() and GetUnitToLocationDistance(bot, stand.pool) or nil
	local paused = RuneRules.LotusYieldFor(bot._lotusYield, stand.mark) ~= nil
	local nearAt = stand.nearAt or stand.arrivedAt
	local left, usedCap = RuneRules.LotusStandLeft(stand, now, dist, paused)
	if not left then
		return false
	end
	bot._lotusStand = nil
	if bot._lotusTake ~= nil and bot._lotusTake.key == stand.mark then
		bot._lotusTake = nil
	end
	if usedCap then
		bot._lotusSkipMark = stand.mark
		bot._lotusSkipPool = nil
	end
	if not IsMeepoCloneBot(bot) then
		pcall(
			print,
			string.format(
				"[SHy-LOTUS] t=%.1f %s stand-end why=left end=%s result=%s stood=%.1f stayed=%.1f away=%.1f dist=%d late=%.1f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				usedCap and "cap" or "open",
				tostring(stand.result or "none"),
				stand.stood or 0,
				nearAt - stand.arrivedAt,
				now - nearAt,
				dist or -1,
				now - stand.mark
			)
		)
	end
	return true
end

-- The lane-busy hold (mode_rune_generic.lua) lets a bot mid-stand in a pool finish it (RuneRules.LotusStandLive, #32 game
-- 242: Bloodseeker left after one lotus of stock=3). [SHy-LOTUS] lane-busy-stay: once per stand, the first time the hold
-- lets it stay.
function MapObjectives.LotusStandHoldsLane(bot)
	-- The left check first: it keeps the stand's last time near up to date while the hold reads it.
	MapObjectives.LotusStandLeftCheck(bot)
	local stand = bot ~= nil and bot._lotusStand or nil
	if stand == nil or stand.pool == nil or not bot:IsAlive() or bot._lotusSkipMark == stand.mark then
		return false
	end
	local now = DotaTime()
	local dist = GetUnitToLocationDistance(bot, stand.pool)
	if not RuneRules.LotusStandLive(stand, RuneRules.LotusSpawnKey(now, MapObjectives.LotusInterval()), now, dist) then
		return false
	end
	if not stand.laneStayLogged and not IsMeepoCloneBot(bot) then
		stand.laneStayLogged = true
		pcall(
			print,
			string.format(
				"[SHy-LOTUS] t=%.1f %s lane-busy-stay result=%s stood=%.1f held=%.1f dist=%d late=%.1f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(stand.result or "none"),
				stand.stood or 0,
				RuneRules.LotusHeld(stand, now),
				dist,
				now - stand.mark
			)
		)
	end
	return true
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
function MapObjectives.ConsiderObjectiveDesireRaw(bot)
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
		-- On the shrine during a trip but unable to act (queued orders, a cast): the mode's Think doesn't run, so the
		-- stand is stepped here (MapObjectives.WisdomStandStep; game 284 t=1687-1691, Invoker).
		if
			bot._wisdomTrip ~= nil
			and loc ~= nil
			and dist <= RuneRules.WISDOM_STAND
			and ok
			and Utils.CanNotUseAction
			and Utils.CanNotUseAction(bot)
		then
			pcall(MapObjectives.WisdomStandStep, bot)
		end
		local maxWalk = MapObjectives.MaxWalk(bot, true)
		local arrive = MapObjectives.ArriveEarlyForDistance(dist, bot)
		local inWisdom, etaW = MapObjectives.InMarkWindow(wInterval, arrive, RuneRules.WisdomStayAfter(dist))
		local cantArrive = false
		local windowEnd = false
		-- Only go when the walk fits the window (it closes 8s after the mark). Game 039, 21:00: Tusk said
		-- "Grabbing the XP shrine" from far away at 20:59, then gave up at 21:08 and went farming (#32).
		if inWisdom and loc ~= nil and type(etaW) == "number" then
			local travel = dist / math.max(250, bot:GetCurrentMovementSpeed())
			local markKey = math.floor(DotaTime() / wInterval + (etaW > 0 and 1 or 0))
			local trip = RuneRules.WisdomTrip(dist, travel, etaW)
			if trip == "window" then
				-- The window closes now (game 068 t=428: a bot on the shrine read cant-arrive travel=0 eta=-8).
				inWisdom = false
				windowEnd = true
			elseif trip == "cant-arrive" then
				inWisdom = false
				cantArrive = true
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
		-- A path fight (MapObjectives.PathFight) comes before the shrine (maintainer, 2026-12-07): while it runs (an attack
		-- order in the last 0.5s) the trip stays past its window, so the bot finishes the fight in this mode; once it ends
		-- with the window gone the trip gives up as why=fight, with no late walk-on (ThinkObjective holds meanwhile). A bot
		-- losing to the creeps (_pathFightLosingAt, last 3s) gives up as why=hp.
		local now = DotaTime()
		local fought = bot._pathFightKind == "wisdom" and bot._pathFightAt ~= nil and now - bot._pathFightAt or nil
		local losing = bot._pathFightLosingKind == "wisdom"
			and bot._pathFightLosingAt ~= nil
			and now - bot._pathFightLosingAt <= 3
		local windowGone = cantArrive or windowEnd or not inWisdom
		bot._wisdomOvertime = nil
		if windowGone and fought ~= nil and fought <= 0.5 and loc ~= nil then
			bot._wisdomOvertime = true
			cantArrive, windowEnd, inWisdom = false, false, true
			etaW = wisdomMark - now
		end
		-- Why there is no shrine trip now, for the give-up line (MapObjectives.NoteWisdomTrip).
		local noWhy = nil
		if windowGone and not bot._wisdomOvertime and fought ~= nil and fought <= 3 then
			noWhy = "fight"
		elseif cantArrive then
			noWhy = "cant-arrive"
		elseif windowEnd or not inWisdom then
			noWhy = "window"
		elseif loc == nil then
			noWhy = "no-shrine"
		elseif dist > maxWalk then
			noWhy = "far"
		elseif hp < 0.45 or losing or bot:WasRecentlyDamagedByAnyHero(3.0) and hp < 0.65 then
			noWhy = "hp"
		elseif MapObjectives.DangerousObjective(bot, loc, 1500) and dist > 700 then
			noWhy = "danger"
		elseif not MapObjectives.IsBestAllyForLocation(bot, loc, MapObjectives.WisdomScore) then
			noWhy = "not-best"
		end
		bot._wisdomNoWhy = noWhy
		if noWhy == nil then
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
			-- Overtime: keep the trip's last desire, so the fight is finished in this mode.
			if bot._wisdomOvertime then
				desire = math.max(desire, bot._wisdomLastDesire or 0)
			end
			bot._wisdomLastDesire = desire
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
		-- A retreat pause (LotusYieldStep) whose spawn window closed: the spawn is dropped. Inside the window the step
		-- below decides.
		local yieldState = bot._lotusYield
		if yieldState ~= nil then
			local floorMark = math.floor(math.max(0, DotaTime()) / lInterval) * lInterval
			if yieldState.mark ~= floorMark or sinceLast > 45 then
				bot._lotusYield = nil
				if yieldState.yielding then
					MapObjectives.LotusStandEnd(bot, "window", nil, yieldState.mark)
				end
			end
		end
		-- A stand the bot walked off without its result ends (stand-end why=left), in or out of the spawn window.
		MapObjectives.LotusStandLeftCheck(bot)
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
					and not RuneRules.LotusAllyTook(
						MapObjectives.LotusPoolRecord(ploc),
						RuneRules.LotusSpawnKey(DotaTime(), lInterval),
						lInterval
					)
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
			local window = spawnOpen and sinceLast >= 0 and sinceLast <= 45
			-- Paused or resumed for retreat this spawn: the claim holds up to LOTUS_RESUME_DIST (retreat walks it off).
			-- A pause from an earlier spawn is gone (game 083: Winter Wyvern resumed at 182 and read gone at 188; her
			-- state would still have read resumed at the next spawn).
			local spawnMark = math.floor(math.max(0, DotaTime()) / lInterval) * lInterval
			-- An ally's take emptied this pool for the spawn the trip is for (RuneRules.LotusAllyTook; live game 131, 6:00:
			-- Templar Assassin took the top lotus at 361.7 and left at 362.7, Dazzle walked on and read `stand-result
			-- result=gone late=23.3` at 383.3). The bot's own take is left to its own skip (_lotusSkipMark). No hold and no
			-- retreat pause for that spawn: the trip is blocked below (tripBlock "ally-took").
			local tripKey = RuneRules.LotusSpawnKey(DotaTime(), lInterval)
			local poolRecord = loc ~= nil and MapObjectives.LotusPoolRecord(loc) or nil
			local allyTook = RuneRules.LotusAllyTook(poolRecord, tripKey, lInterval)
				and poolRecord.by ~= (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
			if allyTook then
				bot._lotusYield = nil
			end
			bot._lotusYield = RuneRules.LotusYieldFor(bot._lotusYield, spawnMark)
			local paused = bot._lotusYield ~= nil
			local beside = window and (dist <= 800 or paused and dist <= RuneRules.LOTUS_RESUME_DIST)
			-- Hit at the pool (#32, game 074 3:00-3:19): the hold pauses while retreat asks for it (RuneRules.LotusYieldStep),
			-- the same as a hit anywhere else, and comes back when retreat drops below the line while the spawn is still
			-- open. Until then a hit doesn't end the hold: the bot fights from the pool area (ThinkObjective).
			local yieldNow = false
			if (beside or paused) and bot._lotusSkipMark ~= spawnMark and not allyTook then
				local stand = bot._lotusStand
				if stand ~= nil and stand.mark ~= spawnMark then
					stand = nil
				end
				local state = bot._lotusYield or { mark = spawnMark }
				local retreatDesire = RetreatDesireNow(bot)
				local capped = stand ~= nil and RuneRules.LotusCapped(stand, DotaTime())
				local open = window and (stand == nil or stand.result == nil)
				local far = type(dist) == "number" and dist > RuneRules.LOTUS_RESUME_DIST
				-- No resume into enemy heroes at the pool, seen there now (last 1s) or within LOTUS_POOL_FOES_MEMORY
				-- (state.foesAt, kept on the pause state only, so the hold at the pool is not affected; game 099 t=184).
				local poolFoesNow = loc ~= nil and HeroesNearLoc(loc, 1200) or 0
				if poolFoesNow > 0 then
					state.foesAt = DotaTime()
				end
				local poolFoes = poolFoesNow > 0
					or state.foesAt ~= nil and DotaTime() - state.foesAt <= RuneRules.LOTUS_POOL_FOES_MEMORY
					or bot._lotusPoolFoesAt ~= nil
						and DotaTime() - bot._lotusPoolFoesAt <= RuneRules.LOTUS_POOL_FOES_MEMORY
				local step = RuneRules.LotusYieldStep(state, retreatDesire, open, capped, far, poolFoes)
				if
					step == "yield"
					and poolFoes
					and not RuneRules.LotusHoldYields(retreatDesire)
					and state.foesLogMark ~= spawnMark
				then
					state.foesLogMark = spawnMark
					pcall(
						print,
						string.format(
							"[SHy-LOTUS] t=%.1f %s resume-skip why=pool-foes foes=%d retreat=%.2f dist=%d",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							poolFoesNow,
							retreatDesire or -1,
							type(dist) == "number" and dist or -1
						)
					)
				end
				if step == "drop" then
					bot._lotusYield = nil
					beside = false
					local ending = capped and "cap" or not open and "window" or "far"
					MapObjectives.LotusStandEnd(bot, ending, retreatDesire, spawnMark)
				elseif step == "yield-start" or step == "yield" then
					bot._lotusYield = state
					beside = false
					yieldNow = true
					if stand ~= nil then
						-- Pause the ring clock: the first think back counts from there.
						stand.lastAt = nil
					end
					if step == "yield-start" then
						MapObjectives.NoteLotusYield(bot, "hold-yield", retreatDesire, dist, stand)
					end
				elseif step == "resume" then
					state.resumed = true
					bot._lotusYield = state
					MapObjectives.NoteLotusYield(bot, "hold-resume", retreatDesire, dist, stand)
				end
			end
			local lostBeside = false
			if beside then
				local hpNow = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
				-- Backstop: do not hold a losing fight on the pool.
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
			-- In the pool, a Healing Lotus stack in a main slot is room too, as in ThinkObjective: the first lotus may fill
			-- the last slot, and the next one in the pool stacks on it (the stand stays for the team's stock estimate).
			local mainRoom = MapObjectives.LotusMainRoom(bot, Item.GetEmptyNonBackpackInventoryAmount(bot), dist)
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
			-- Already in the pool area: enemies there are a fight, and retreat decides it (LotusHoldYields above).
			-- Game 074 t=184/191: pool-foes dropped Winter Wyvern's hold inside the pool, then it came back 2s later.
			if tripBlock == "pool-foes" and beside and dist <= RuneRules.LOTUS_AREA then
				tripBlock = nil
			end
			-- An ally's take emptied this pool for this spawn (allyTook above): the trip ends.
			if tripBlock == nil and allyTook then
				tripBlock = "ally-took"
				if bot._lotusGoingLogged == true or beside or contester then
					NoteLotusAllyTook(bot, loc, poolRecord, tripKey)
				end
			end
			-- The way there (#32, game 095: Viper's walk into Radiant's half). Not while already in the pool area.
			if tripBlock == "pool-foes" then
				bot._lotusPoolFoesAt = DotaTime()
			elseif tripBlock == nil and loc ~= nil and not (beside and dist <= RuneRules.LOTUS_AREA) then
				local route = LotusRouteState(bot, loc, dist)
				local now = DotaTime()
				route.dist = type(dist) == "number" and dist or nil
				route.contester = contester
				route.withBot = #friends
				route.poolFoesAgo = bot._lotusPoolFoesAt ~= nil and now - bot._lotusPoolFoesAt or nil
				-- The farm mode refreshes _farmWithdrawUntil (now + 1) on every enemy-half-withdraw think.
				route.withdrawAgo = bot._farmWithdrawUntil ~= nil and now - bot._farmWithdrawUntil or nil
				tripBlock = RuneRules.LotusRouteBlock(route)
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
			if yieldNow then
				inLotus = false
			end
			-- A path fight (MapObjectives.PathFight) comes before the lotus (maintainer, 2026-12-07): while it runs (an
			-- attack order in the last 0.5s) the trip stays past its window; once it ends with the window gone the trip
			-- ends as why=path-fight, with no late walk-on. A bot losing to the creeps ends it as why=low-hp.
			local lotusFought = bot._pathFightKind == "lotus"
					and bot._pathFightAt ~= nil
					and DotaTime() - bot._pathFightAt
				or nil
			local lotusLosing = bot._pathFightLosingKind == "lotus"
				and bot._pathFightLosingAt ~= nil
				and DotaTime() - bot._pathFightLosingAt <= 3
			bot._lotusOvertime = nil
			if not inLotus and not yieldNow and tripBlock == nil and lotusFought ~= nil and lotusFought <= 0.5 then
				inLotus = true
				bot._lotusOvertime = true
			end
			local failWhy = "blocked"
			if yieldNow then
				failWhy = "retreat-yield"
			elseif tripBlock ~= nil then
				failWhy = tripBlock
			elseif not inLotus then
				if lotusFought ~= nil and lotusFought <= 3 then
					failWhy = "path-fight"
				elseif count == 0 and type(etaL) == "number" and etaL < -1.5 then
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
			elseif hp < 0.28 or lotusLosing then
				failWhy = "low-hp"
			elseif danger and dist > 700 then
				failWhy = "danger"
			elseif fightNow and not beside then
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
				and not lotusLosing
				and not (danger and dist > 700)
				-- A hit ends a walk; at the pool only retreat ends the hold (LotusHoldYields).
				and not (fightNow and not beside)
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
					-- Has to beat laning and a nearby fight, or Think never runs and they never say it. It no longer
					-- beats a retreat that wants out after a hit: LotusHoldYields drops the hold above. The stand ends on
					-- its own when the bot's lotuses show the result (LotusStandThink), not 45s after the spawn.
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
				-- Overtime (a path fight past the window): keep the trip's last desire, so the fight ends in this mode.
				if bot._lotusOvertime then
					desire = math.max(desire, bot._lotusLastDesire or 0)
				end
				bot._lotusLastDesire = desire
				return desire, loc, "lotus", etaL
			end
			-- The trip is over (not a retreat pause): its take state goes, so a new trip to the pool in the same spawn
			-- does not read the last one's lotus as just taken (RuneRules.LotusTakeKeep, game 129 t=545).
			if bot._lotusTake ~= nil and not RuneRules.LotusTakeKeep(failWhy, bot._lotusYield ~= nil) then
				bot._lotusTake = nil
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
-- A Healing Lotus (item_famango, stacks to 3) in a main slot (0-5): the next lotus stacks onto it and needs no free slot.
function MapObjectives.HasLotusStackInMain(bot)
	local slot = bot:FindItemSlot("item_famango")
	return slot ~= nil and slot >= 0 and slot <= 5
end
-- Room for a lotus on the bot: a free main slot, or in the pool (dist within RuneRules.LOTUS_AREA) a stack to add to.
-- The stack used to count only in the 45 s after a spawn. Game 251: Silencer t=1046, Lion t=1344 and Techies t=2104 came
-- 84 to 146 s after one, took a lotus into their last free slot and left (why=room) a pool that had held three.
function MapObjectives.LotusMainRoom(bot, freeSlots, dist)
	if (freeSlots or 0) > 0 then
		return true
	end
	return type(dist) == "number" and dist <= RuneRules.LOTUS_AREA and MapObjectives.HasLotusStackInMain(bot)
end

-- One step of the stand on the shrine (within RuneRules.WISDOM_STAND): the stand clock, its XP baseline, and the
-- taken / covered line once it is done. ThinkObjective runs it, and the trip's desire too while the bot can't act
-- (MapObjectives.ConsiderObjectiveDesireRaw): game 284 t=1687-1691, Invoker stood on the shrine with three queued
-- orders that held every mode's Think (`[SHy-STUCK] queue-cleared` at t=1691); the engine paid him (`XP Fountain: Unit
-- npc_dota_hero_invoker gains 800 XP`) before his stand clock started, and the trip ended `give-up why=window dist=139
-- late=13` with no taken line.
function MapObjectives.WisdomStandStep(bot)
	local now = DotaTime()
	-- The bot handle has no GetCurrentXP (game 069: 3 stands printed covered xp=+0; the [SHy-API] dump lists only
	-- GetXPNeededToLevel), so the gain is read from the XP still needed to level and the level (RuneRules.XpGain).
	local xp = { needed = bot:GetXPNeededToLevel(), level = bot:GetLevel() }
	local interval = MapObjectives.WisdomInterval()
	local mark = RuneRules.WisdomStandMark(now, interval)
	local standFrom = RuneRules.WisdomStandFrom(bot._wisdomStandSince, mark, now)
	if bot._wisdomStandSince == nil or standFrom ~= bot._wisdomStandSince then
		-- First think on the shrine, or the mark passed while standing: the clock and the XP baseline start
		-- now, so creep XP from before the mark doesn't read as the shrine's.
		-- [SHy-WISDOM] early xp=+N: what a stand gained before the mark (games 083-085 printed 203-679 there as
		-- `taken ... late=419`: the previous mark's XP left at the shrine, or creep XP; creeps= tells them apart).
		local before = bot._wisdomXpAtStand
		if bot._wisdomStandSince ~= nil and before ~= nil then
			local earlyGain, earlyLevel = RuneRules.XpGain(before.needed, before.level, xp.needed, xp.level)
			pcall(
				print,
				string.format(
					"[SHy-WISDOM] t=%.0f %s early xp=+%d lvlup=%s stood=%.1f creeps=%d",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					earlyGain,
					earlyLevel and "yes" or "no",
					now - bot._wisdomStandSince,
					#(bot:GetNearbyLaneCreeps(1200, true) or {}) + #(bot:GetNearbyNeutralCreeps(1200) or {})
				)
			)
		end
		bot._wisdomStandSince = standFrom
		bot._wisdomXpAtStand = xp
	else
		local start = bot._wisdomXpAtStand
		local gain, leveled = 0, false
		if start ~= nil then
			gain, leveled = RuneRules.XpGain(start.needed, start.level, xp.needed, xp.level)
		end
		-- The stand runs the countdown out; a small gain doesn't end it (RuneRules.WisdomStandDone).
		local done, label = RuneRules.WisdomStandDone(now - bot._wisdomStandSince, gain, leveled)
		if mark >= interval and now >= mark and done then
			bot._wisdomClaimedMark = mark
			pcall(
				print,
				string.format(
					"[SHy-WISDOM] t=%.0f %s %s xp=+%d min=%d lvlup=%s stood=%.1f late=%.0f",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					-- covered: stood the countdown out with a gain under min (the shrine's payout can't be read)
					label,
					gain,
					RuneRules.WISDOM_BIG_XP,
					leveled and "yes" or "no",
					now - bot._wisdomStandSince,
					now - mark
				)
			)
			bot._wisdomStandSince = nil
			bot._wisdomXpAtStand = nil
		end
	end
end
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
			-- Creeps on the way: clear a wave ahead or hit back, before the shrine (MapObjectives.PathFight).
			if onShrine == nil and MapObjectives.PathFight(bot, loc, kind, dist) then
				return true
			end
			-- The fight ran past the window (overtime): no late walk-on; the trip gives up on the next desire (why=fight).
			if bot._wisdomOvertime then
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
		-- 280 only says "near the shrine" (at 14:00 Techies stood ~280 out "covering" it and got nothing). Stand at
		-- RuneRules.WISDOM_STAND (220, inside the 300 capture radius). The old 100 was never reached: the shrine's
		-- ring (RingRadius 100) stops a hero at ~140 (game 068), so no stand was timed and nothing claimed.
		if dist > RuneRules.WISDOM_STAND then
			bot._wisdomStandSince = nil
			bot._wisdomXpAtStand = nil
			if not bot:IsCastingAbility() and not bot:IsChanneling() then
				bot:Action_MoveToLocation(loc)
			end
			return true
		end
		MapObjectives.WisdomStandStep(bot)
		-- Covering the shrine is enough. An attack or a spell does not cancel it: fight from the spot.
		MapObjectives.StandFight(bot, loc, RuneRules.WISDOM_STAND, "wisdom")
		return true
	end

	if kind ~= "lotus" then
		return false
	end
	-- The stand's result from the bot's own lotuses (RuneRules.LotusStandStep): gone / cap end the trip for this spawn.
	if dist <= RuneRules.LOTUS_NEAR and MapObjectives.LotusStandThink(bot, loc, dist) then
		return false
	end
	-- Out of the pool area: step back in. A spell in progress finishes first. Stopping on the lip never grants the lotus.
	if dist > RuneRules.LOTUS_AREA and dist <= 700 then
		if
			not bot:IsCastingAbility()
			and not bot:IsChanneling()
			and bot:GetCurrentActionType() ~= BOT_ACTION_TYPE_USE_ABILITY
		then
			bot:Action_MoveToLocation(loc)
		end
		MarkLotusDo(bot, "move-lip")
		return true
	end

	-- Outnumbered on the way: walk back instead of standing still (it returned with no order, game 044 review).
	if #enemies > 0 and #enemies > #allies and dist > RuneRules.LOTUS_AREA then
		MarkLotusDo(bot, "outnumbered")
		local fountain = GetShopLocation(GetTeam(), SHOP_HOME)
		if fountain ~= nil then
			bot:Action_MoveToLocation(fountain)
		end
		return true
	end
	-- No hero fights from this mode on the way (game 048 38:58: it attacked Phoenix 1v1 on the way). A hit ends the
	-- trip (fightNow) and the attack / retreat modes take the fight.
	if dist > RuneRules.LOTUS_AREA then
		-- Creeps on the way: clear a wave ahead or hit back, before the lotus (MapObjectives.PathFight).
		if MapObjectives.PathFight(bot, loc, kind, dist) then
			MarkLotusDo(bot, "path-fight")
			return true
		end
		-- The fight ran past the window (overtime): no late walk-on; the trip ends on the next desire (why=path-fight).
		if bot._lotusOvertime then
			MarkLotusDo(bot, "path-fight-end")
			return true
		end
		bot:Action_MoveToLocation(loc)
		MarkLotusDo(bot, "move")
		return true
	end
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	-- A full main inventory puts the lotus in the backpack, where it sits unused. A Healing Lotus already in a main slot
	-- takes the next one as a charge (items.txt item_famango: ItemStackable 1, ItemStackableMax 3; the recipe turns three
	-- into a Great Healing Lotus in that slot), so it is room too. Test game on 9bc4e25, t=1735: Huskar's first lotus
	-- filled his last slot, he read "full" and left a pool with more lotuses in it.
	if Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0 and not MapObjectives.HasLotusStackInMain(bot) then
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
	-- Leave right after the lotus is taken (RuneRules.LotusTakeStep).
	local interval = MapObjectives.LotusInterval()
	local mark = math.floor(math.max(0, DotaTime()) / interval) * interval
	local have = LotusValueOf(bot)
	-- Keyed to the spawn the trip is for, not to the last mark (RuneRules.LotusTakeFor, game 128 t=536).
	local take = RuneRules.LotusTakeFor(bot._lotusTake, RuneRules.LotusSpawnKey(DotaTime(), interval), loc, have)
	bot._lotusTake = take
	-- The team's stock estimate for this spawn (RuneRules.LotusStock): while it says more remain, the take waits longer
	-- for the next lotus (LOTUS_STOCK_WAIT).
	local stock = RuneRules.LotusStock(MapObjectives.LotusPoolRecord(loc), take.key, interval)
	local step, after, gap = RuneRules.LotusTakeStep(take, have, DotaTime(), stock)
	if step == "leave" then
		bot._lotusSkipMark = mark
		bot._lotusSkipPool = loc
		bot._lotusTake = nil
		MarkLotusDo(bot, "taken")
		local hero = (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
		-- The pickups stopped: the pool is empty for the team until the next spawn (skip why=ally-took).
		MapObjectives.NoteLotusEmptied(loc, take.taken or 0, hero)
		pcall(
			print,
			string.format(
				"[SHy-LOTUS] t=%.1f %s taken-leave after=%.1f gap=%.1f value=%d taken=%d stock=%d",
				DotaTime(),
				hero,
				after or -1,
				gap or -1,
				have,
				take.taken or 0,
				stock
			)
		)
		return false
	end
	ActInsideLotus(bot, loc, dist <= gather)
	return true
end

-- The lotus stand (#32, game 074): remember the bot's lotuses when it comes to the pool for a spawn, then read the
-- result from them (RuneRules.LotusStandStep). [SHy-LOTUS] stand-result result=taken|gone|cap item=<lotuses now>
-- value=<before>-><now> walked=<think s on the way in> stood=<s in the pluck ring> held=<s since the arrival within 200>
-- late=<s since the spawn>.
-- Returns true when the stand ended without a lotus (gone / cap: the spawn is skipped, _lotusSkipMark).
function MapObjectives.LotusStandThink(bot, loc, dist)
	local now = DotaTime()
	local interval = MapObjectives.LotusInterval()
	-- The spawn this stand is for: the next one while walking in before it (the walk window opens 32s before).
	local key = RuneRules.LotusSpawnKey(now, interval)
	if key < interval then
		return false
	end
	local value = LotusValueOf(bot)
	-- An earlier visit's stand that the bot walked off is dropped here too, so its arrival is never read again (games 239
	-- and 241: held=68.9 / 85.6 on a later pass-by).
	MapObjectives.LotusStandLeftCheck(bot)
	local stand = bot._lotusStand
	if stand == nil or stand.mark ~= key or stand.pool == nil or (stand.pool - loc):Length2D() > 300 then
		stand = RuneRules.NewLotusStand(key, value)
		stand.pool = loc
		stand.from = value
		bot._lotusStand = stand
	end
	local result, stood, held, walked =
		RuneRules.LotusStandStep(stand, now, value, dist, EnemyInLotusRing(bot, loc), bot:GetCurrentMovementSpeed())
	if result == "wait" or result == stand.logged then
		return result == "gone" or result == "cap"
	end
	stand.logged = result
	-- The stand has its result: a pause for retreat in this spawn is over (a resumed hold is not dropped as "window"
	-- once the lotus is taken: the take step leaves a second after the last lotus).
	bot._lotusYield = nil
	if not IsMeepoCloneBot(bot) then
		pcall(
			print,
			string.format(
				"[SHy-LOTUS] t=%.1f %s stand-result result=%s item=%s value=%d->%d walked=%.1f stood=%.1f held=%.1f late=%.1f dist=%d stock=%d",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				result,
				LotusItemsText(bot),
				stand.from or 0,
				value,
				walked,
				stood,
				held,
				now - key,
				dist,
				RuneRules.LotusStock(MapObjectives.LotusPoolRecord(loc), key, interval)
			)
		)
	end
	if result == "taken" then
		-- The take step leaves a second later (a next lotus in the pool comes 0.45s after the first).
		return false
	end
	if result == "gone" then
		-- Stood in the pool and nothing came: empty for this spawn (no by=, so no ally-took skip; the stock estimate for
		-- the next spawn counts from here).
		MapObjectives.NoteLotusEmptied(loc, 0, nil)
	end
	bot._lotusSkipMark = key
	-- gone: the bot stood in the pool and nothing came, so the team counts the pool checked (LotusCheckedThisMark).
	-- cap: it never stood there long enough to tell.
	bot._lotusSkipPool = result == "gone" and loc or nil
	bot._lotusTake = nil
	MarkLotusDo(bot, result)
	return true
end

-- Shrine trip lines (#32, game 039: Tusk announced the shrine after respawning and was farming 14s later; no line said
-- why). One go line per mark is printed above; this adds the end of a trip:
--   [SHy-WISDOM] t= <hero> give-up why=<cant-arrive|window|far|hp|danger|not-best|dead|crisis|defending> dist= late=
--   trip= stood=   (stood: seconds on this trip's stand clock, -1 when it ran none; game 284: Invoker gave up at
--   dist=139 with his stand cut short, held off the shrine by stuck queued orders until 2s before the window closed)
--   [SHy-WISDOM] t= <hero> taken|covered xp=+N stood= late= charges= cd=   (from ThinkObjective; covered: 3.5s on
--   the shrine and no XP seen)
-- late: seconds since the 7:00 mark (negative before it).
local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end
function MapObjectives.NoteWisdomTrip(bot, kind, loc)
	local now = DotaTime()
	local interval = MapObjectives.WisdomInterval()
	if kind == "wisdom" and loc ~= nil then
		if bot._wisdomTrip == nil then
			bot._wisdomTrip = { loc = loc, at = now }
		end
		bot._wisdomTrip.seen = now
		return
	end
	local trip = bot._wisdomTrip
	if trip == nil then
		return
	end
	bot._wisdomTrip = nil
	local mark = math.floor((now + 40) / interval) * interval
	if bot._wisdomClaimedMark == mark or bot._wisdomClaimedMark == mark - interval then
		return
	end
	-- One give-up line per bot and mark (a go / skip can flip within one mark: game 067, Puck go t=397, skip t=404).
	if bot._wisdomGiveUpMark == mark then
		return
	end
	bot._wisdomGiveUpMark = mark
	local why = bot._wisdomNoWhy or bot._lotusWhy or "?"
	local standSince = bot._wisdomStandSince
	pcall(
		print,
		string.format(
			"[SHy-WISDOM] t=%.0f %s give-up why=%s dist=%d late=%.0f trip=%.0fs stood=%.1f",
			now,
			HeroName(bot),
			tostring(why),
			bot:IsAlive() and GetUnitToLocationDistance(bot, trip.loc) or -1,
			now - mark,
			now - trip.at,
			standSince ~= nil and standSince >= trip.at and now - standSince or -1
		)
	)
end
function MapObjectives.ConsiderObjectiveDesire(bot)
	local desire, loc, kind, eta = MapObjectives.ConsiderObjectiveDesireRaw(bot)
	if bot ~= nil then
		pcall(MapObjectives.NoteWisdomTrip, bot, desire ~= nil and desire > 0 and kind or nil, loc)
		-- The trip's eta to its mark, for the path-fight budget (MapObjectives.PathFight): the same number its gate read.
		if desire ~= nil and desire > 0 and type(eta) == "number" then
			bot._mapObjEta = { kind = kind, eta = eta, at = DotaTime() }
		else
			bot._mapObjEta = nil
		end
	end
	return desire, loc, kind, eta
end

return MapObjectives
