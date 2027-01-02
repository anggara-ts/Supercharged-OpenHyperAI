-- Rune mode. Walks to bounty and power runes. Wisdom shrine is not handled here.
local RuneMode = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local RuneRules = require(GetScriptDirectory() .. "/lib/systems/rune_rules")
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
local bot = GetBot()
local currentMinute = 0
local currentSecond = 0
local hasBottle = false
local runeIds = { RUNE_BOUNTY_1, RUNE_BOUNTY_2, RUNE_POWERUP_1, RUNE_POWERUP_2 }
-- After 1:00, a rune the status calls available but the game says is not there (GetRuneType -1)
-- while its spot is in our vision counts as missing, for every check in this file. Game 016: the
-- 2:00 water rune on the bottom power spot was taken, the status stayed "up", and Invoker looped
-- pick-up / move-on there from 2:30 to 2:45 (a skip only covered one of the pick-up paths).
-- Before 1:00 the horn spots are left to the no-rune check in the pick-up branch.
-- Every rune is registered for the sweep: bounty gold lies off the spawn point, and an unpicked
-- river rune leaves the next one spawning next to it (user report, game 016).
local function IsRiverRune(id)
	return id == RUNE_POWERUP_1 or id == RUNE_POWERUP_2
end
-- Sweep length: one 160 lap (2.4s) for every rune; a river rune next to an unpicked one lies as
-- close as bounty gold does.
-- Bounty circle walk off (user call); see RuneMode.NoteBountyGrab.
local BOUNTY_SWEEP_ON = false
local function SweepTime(id)
	return 2.4
end
-- Spawn cycle: jungle bounties every 240s (8 logged games: first seen up at 4:00, 8:00, 12:00,
-- 16:00, 20:00 ..., never at 3-minute marks; the bountyDue check below uses the same), river
-- runes every 120s (water at 2:00 and 4:00, power runes from 6:00).
local BOUNTY_CYCLE = 240
local function RuneCycle(id)
	return IsRiverRune(id) and 120 or BOUNTY_CYCLE
end
-- What is at a river rune spot the API cannot pick up (game 017: river gold seen in game, type -1
-- or type 5 with pick-ups failing at distance 0). Prints units and dropped items within 350 of
-- the spawn point, once per spot per 60s.
local function LogRuneSpot(id, why)
	bot._runeSpotLogAt = bot._runeSpotLogAt or {}
	if DotaTime() < (bot._runeSpotLogAt[id] or -999) then
		return
	end
	bot._runeSpotLogAt[id] = DotaTime() + 60
	local loc = GetRuneSpawnLocation(id)
	local units, items = {}, {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL) or {}) do
		if unit ~= nil and not unit:IsNull() and GetUnitToLocationDistance(unit, loc) <= 350 and not unit:IsHero() then
			units[#units + 1] = unit:GetUnitName()
		end
	end
	for _, droppedItem in pairs(GetDroppedItemList() or {}) do
		if droppedItem ~= nil and droppedItem.item ~= nil and droppedItem.location ~= nil then
			local dx, dy = droppedItem.location.x - loc.x, droppedItem.location.y - loc.y
			if dx * dx + dy * dy <= 350 * 350 then
				items[#items + 1] = droppedItem.item:GetName()
			end
		end
	end
	local okT, rType = pcall(GetRuneType, id)
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.1f spot rune=%s why=%s type=%s status=%s units=%s items=%s",
			DotaTime(),
			tostring(id),
			why,
			tostring(okT and rType),
			tostring(GetRuneStatus(id)),
			#units > 0 and table.concat(units, ",") or "-",
			#items > 0 and table.concat(items, ",") or "-"
		)
	)
end
local RawGetRuneStatus = GetRuneStatus
local function GetRuneStatus(id)
	local status = RawGetRuneStatus(id)
	-- A river rune a bot found empty on arrival (type -1, the pick-up failed) reads missing until the next spawn.
	-- Game 043, 25:10: the old rule here (available + type -1 + spot in vision = missing) hid a real power rune
	-- (`spot rune=1 type=-1 status=1`, Pudge 425 away) and the team walked past it. Type -1 alone is no proof.
	if
		status == RUNE_STATUS_AVAILABLE
		and bot._staleCycle ~= nil
		and bot._staleCycle[id] == math.floor(DotaTime() / RuneCycle(id))
	then
		return RUNE_STATUS_MISSING
	end
	return status
end
local hpRatio, mpRatio, botPosition, activeMode, activeModeDesire, assignedLane
local nearbyAllies, nearbyEnemies
local humanClaimTime = {}
-- Early-game console trace. Grep [SHy-RUNE]. While a bot is within 1600 of a rune before 6:10
-- (covers the 2:00 and 4:00 water runes and the 6:00 power rune): a line whenever the reason
-- changes, and a stuck line at most every 10s (was one a second per bot until game 037).
local RUNE_DBG_UNTIL = 370
local runeWhy = "none"
local dbgAt = -100
local dbgWhy = ""
local dbgLoc = nil
local dbgStuckLogAt = -100
-- Diagnostic (#32, maintainer: bots walk right past a power rune without taking it). When a power rune is up
-- within 600 and this decision is something else, say which rule won. At most every 20s per bot.
local function IsPickupWhy(why)
	return why == "underfoot" or string.sub(why, 1, 6) == "power-" or string.sub(why, 1, 7) == "status-"
end
local function LogPowerRuneSkip(why)
	if IsPickupWhy(tostring(why)) or DotaTime() < 0 or DotaTime() < (bot._powerSkipLogAt or -999) then
		return
	end
	for _, id in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
		if GetRuneStatus(id) == RUNE_STATUS_AVAILABLE then
			local runeType = GetRuneType(id)
			local dist = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(id))
			if dist <= 600 and runeType ~= RUNE_BOUNTY and not (RUNE_WATER ~= nil and runeType == RUNE_WATER) then
				bot._powerSkipLogAt = DotaTime() + 20
				pcall(
					print,
					string.format(
						"[SHy-RUNE] t=%.0f %s powerrune-near-skip spot=%d type=%s dist=%d why=%s pass=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						id,
						tostring(runeType),
						dist,
						tostring(why),
						tostring(bot._passWhy)
					)
				)
				return
			end
		end
	end
end
local function give(desire, why)
	if why ~= nil then
		runeWhy = why
		pcall(LogPowerRuneSkip, why)
	end
	return desire
end
local function ModeTag(mode)
	if mode == BOT_MODE_NONE then
		return "none"
	end
	if mode == BOT_MODE_LANING then
		return "laning"
	end
	if mode == BOT_MODE_ATTACK then
		return "attack"
	end
	if mode == BOT_MODE_ROAM then
		return "roam"
	end
	if mode == BOT_MODE_RETREAT then
		return "retreat"
	end
	if mode == BOT_MODE_FARM then
		return "farm"
	end
	if mode == BOT_MODE_WARD then
		return "ward"
	end
	if mode == BOT_MODE_RUNE then
		return "rune"
	end
	if mode == BOT_MODE_TEAM_ROAM then
		return "team_roam"
	end
	if BOT_MODE_LOTUS_POOL ~= nil and mode == BOT_MODE_LOTUS_POOL then
		return "lotus"
	end
	if BOT_MODE_WISDOM_SHRINE ~= nil and mode == BOT_MODE_WISDOM_SHRINE then
		return "wisdom"
	end
	if BOT_MODE_OUTPOST ~= nil and mode == BOT_MODE_OUTPOST then
		return "outpost"
	end
	return "m" .. tostring(mode)
end
-- One line per rune spawn when a Roshan call would have kept this bot off a power rune it is about a
-- second from, and it takes the rune anyway (game 092, [SHy-RUNE] why=near).
function RuneMode.LogRoshanNearTake(id, dist)
	local logKey = id .. ":" .. math.floor(DotaTime() / RuneCycle(id))
	if bot._passNearKey == logKey then
		return
	end
	bot._passNearKey = logKey
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s passing-take spot=%d type=%s dist=%d why=near mode=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			id,
			tostring(GetRuneType(id)),
			dist,
			ModeTag(bot:GetActiveMode())
		)
	)
end
local function RuneTag(id)
	if id == RUNE_BOUNTY_1 then
		return "b1"
	end
	if id == RUNE_BOUNTY_2 then
		return "b2"
	end
	if id == RUNE_POWERUP_1 then
		return "p1"
	end
	if id == RUNE_POWERUP_2 then
		return "p2"
	end
	return tostring(id)
end
local function StatusTag(status)
	if status == RUNE_STATUS_AVAILABLE then
		return "up"
	end
	if status == RUNE_STATUS_MISSING then
		return "miss"
	end
	if status == RUNE_STATUS_UNKNOWN then
		return "unk"
	end
	return tostring(status)
end
local function ActTag(action)
	if action == BOT_ACTION_TYPE_IDLE then
		return "idle"
	end
	if action == BOT_ACTION_TYPE_MOVE_TO then
		return "move"
	end
	if action == BOT_ACTION_TYPE_ATTACK then
		return "attack"
	end
	if action == BOT_ACTION_TYPE_PICK_UP_RUNE then
		return "pickup"
	end
	if action == BOT_ACTION_TYPE_USE_ABILITY then
		return "ability"
	end
	return "a" .. tostring(action)
end
local function HeroTag()
	local name = string.gsub(bot:GetUnitName() or "?", "npc_dota_hero_", "")
	local team = GetTeam() == TEAM_RADIANT and "r" or "d"
	-- Meepo clones get their own tag: can a clone pick up a rune? (discussion #50, "not confirmed yet")
	return name .. "/" .. team .. (Fu.IsMeepoClone(bot) and "/clone" or "")
end
-- Did the pick-up order take the rune? 1.5s after the order the spot's status says (#50: Meepo clones and runes).
-- One line per order: [SHy-RUNE] <hero>/<team>[/clone] pickup-result rune= taken=yes|no.
local function CheckPickupResult()
	local check = bot._pickupResult
	if check == nil or DotaTime() < check.at + 1.5 then
		return
	end
	bot._pickupResult = nil
	local status = GetRuneStatus(check.id)
	pcall(
		print,
		string.format(
			"[SHy-RUNE] %s t=%.1f pickup-result rune=%s taken=%s status=%s",
			HeroTag(),
			DotaTime(),
			tostring(check.id),
			status == RUNE_STATUS_AVAILABLE and "no" or "yes",
			tostring(status)
		)
	)
end
local function NearRune()
	local bestId, bestDist = nil, math.huge
	local parts = {}
	for idx = 1, #runeIds do
		local rune = runeIds[idx]
		local dist = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(rune))
		parts[#parts + 1] = string.format("%s:%s:%.0f", RuneTag(rune), StatusTag(GetRuneStatus(rune)), dist)
		if dist < bestDist then
			bestId, bestDist = rune, dist
		end
	end
	return bestId, bestDist, table.concat(parts, " ")
end
function RuneMode.RuneDbg(desire)
	local ok, err = pcall(function()
		local now = DotaTime()
		if now > RUNE_DBG_UNTIL then
			return
		end
		local nearId, nearDist, runeList = NearRune()
		local why = runeWhy or "?"
		local inRune = activeMode == BOT_MODE_RUNE
		if nearDist > 1600 and not inRune and (desire or 0) <= 0 then
			return
		end
		local loc = bot:GetLocation()
		local moved = dbgLoc and Fu.GetDistance(dbgLoc, loc) or -1
		local elapsed = now - dbgAt
		local changed = why ~= dbgWhy
		if elapsed < 0.25 or (not changed and elapsed < 1) then
			return
		end
		local stuck = (elapsed >= 0.8 and nearDist <= 900 and moved >= 0 and moved < 40) and 1 or 0
		dbgAt = now
		dbgWhy = why
		dbgLoc = loc
		-- Game 037: 1,318 trace lines in 0:00-2:00 (one a second per bot). Print one line per
		-- decision (why changes), plus a stuck line at most every 10s. Meepo clones stay quiet.
		if Fu.IsMeepoClone(bot) then
			return
		end
		if not changed then
			if stuck == 0 or now < dbgStuckLogAt then
				return
			end
			dbgStuckLogAt = now + 10
		end
		local runeInfo = bot.rune and bot.rune.normal
		local best = "none"
		if runeInfo ~= nil and runeInfo.location ~= nil then
			best = string.format(
				"%s:%s:%.0f",
				RuneTag(runeInfo.location),
				StatusTag(runeInfo.status),
				runeInfo.distance or -1
			)
		end
		print(
			string.format(
				"[SHy-RUNE] %s t=%.1f xy=%.0f,%.0f pos=%s mode=%s/%.2f des=%.2f why=%s best=%s near=%s:%.0f commit=%s n=%d/%d act=%s runeDo=%s moved=%.0f stuck=%d hp=%.2f cant=%s q=%d runes=%s",
				HeroTag(),
				now,
				loc.x,
				loc.y,
				tostring(botPosition),
				ModeTag(activeMode),
				activeModeDesire or 0,
				desire or 0,
				why,
				best,
				RuneTag(nearId),
				nearDist,
				bot._earlyRuneCommit and "1" or "0",
				#(nearbyEnemies or {}),
				#(nearbyAllies or {}),
				ActTag(bot:GetCurrentActionType()),
				tostring(bot._runeDo or "-"),
				moved,
				stuck,
				hpRatio or 0,
				Fu.CanNotUseAction(bot) and "1" or "0",
				bot.NumQueuedActions and bot:NumQueuedActions() or 0,
				runeList
			)
		)
	end)
	if not ok then
		print("[SHy-RUNE] err " .. tostring(err))
	end
end
local function doing(name)
	bot._runeDo = name
	if DotaTime() > RUNE_DBG_UNTIL or name == bot._runeDoPrev or Fu.IsMeepoClone(bot) then
		return
	end
	local nearDist = select(2, NearRune())
	if nearDist > 1600 and DotaTime() > 0 then
		return
	end
	bot._runeDoPrev = name
	local loc = bot:GetLocation()
	print(
		string.format(
			"[SHy-RUNE] %s t=%.1f do=%s xy=%.0f,%.0f mode=%s",
			HeroTag(),
			DotaTime(),
			name,
			loc.x,
			loc.y,
			ModeTag(bot:GetActiveMode())
		)
	)
end
local function IsHumanClaimingRune(runeId)
	local runeLocation = GetRuneSpawnLocation(runeId)
	if humanClaimTime[runeId] and GameTime() - humanClaimTime[runeId] < 5 then
		return true
	end
	for playerIndex = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(playerIndex)
		if member ~= nil and member:IsAlive() and not member:IsBot() then
			if GetUnitToLocationDistance(member, runeLocation) < 2000 then
				humanClaimTime[runeId] = GameTime()
				return true
			end
			local ping = member:GetMostRecentPing()
			if
				ping ~= nil
				-- A ward spot ping (#523 `!wardrec`) is no rune claim.
				and Fu.Utils.GameStates.wardRecord ~= true
				and ping.normal_ping
				and Fu.GetDistance(ping.location, runeLocation) < 800
				and GameTime() - ping.time < 5
			then
				humanClaimTime[runeId] = GameTime()
				return true
			end
		end
	end
	return false
end
-- [SHy-RUNE] watch: every 20s, all game, one bot per team prints all four rune slots: status,
-- type, time since seen, whether the spot is in vision, and the closest ally bot with its mode.
-- For river spots with an ally within 1200 it also prints the spot log (units and items there).
-- To see why a rune that is lying there is not taken (game 017, 16:50: top river spot with an
-- arcane rune and gold, nobody took them; the trace stops at 6:10).
local function IsTeamLogger()
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsBot() then
			return member == bot
		end
	end
	return false
end
-- Other rune ids at a river spot. The bot API has RUNE_BOUNTY_1..4 from the old map, but these
-- bots only track 4 ids. Game 019, 0:00: the river gold lay right under Medusa (top) and Queen of
-- Pain, Pudge and Techies (bottom) for 13s, read as a bounty on the river power-rune id, and
-- PickUpRune on that id did nothing. If the horn gold sits under another id at the same spot, a
-- pickup on that id may work. Ids 0-7 whose spawn point is within 400 of the river spot.
local altIds = {}
local function AltRuneIds(id)
	if altIds[id] ~= nil then
		return altIds[id]
	end
	local list = {}
	local okB, base = pcall(GetRuneSpawnLocation, id)
	if okB and base ~= nil then
		for candidateId = 0, 7 do
			local tracked = false
			for _, trackedId in ipairs(runeIds) do
				if trackedId == candidateId then
					tracked = true
				end
			end
			if not tracked then
				local okL, loc = pcall(GetRuneSpawnLocation, candidateId)
				if okL and loc ~= nil and (loc - base):Length2D() <= 400 then
					list[#list + 1] = candidateId
				end
			end
		end
	end
	altIds[id] = list
	return list
end
-- One-time probe per team at the horn (0.0-1.5s) and once before it (-60s): rune ids 0-7 with
-- their constant name, spawn point, status and type.
local RUNE_NAMES = {}
for _, pair in ipairs({
	{ RUNE_POWERUP_1, "RUNE_POWERUP_1" },
	{ RUNE_POWERUP_2, "RUNE_POWERUP_2" },
	{ RUNE_BOUNTY_1, "RUNE_BOUNTY_1" },
	{ RUNE_BOUNTY_2, "RUNE_BOUNTY_2" },
	{ RUNE_BOUNTY_3, "RUNE_BOUNTY_3" },
	{ RUNE_BOUNTY_4, "RUNE_BOUNTY_4" },
}) do
	if pair[1] ~= nil then
		RUNE_NAMES[pair[1]] = pair[2]
	end
end
function RuneMode.RuneProbe()
	local now = DotaTime()
	local stage = (now >= -60 and now < -50) and "pre" or (now >= 0 and now <= 1.5) and "horn" or nil
	if stage == nil or RuneMode["_runeProbe_" .. stage] or not IsTeamLogger() then
		return
	end
	RuneMode["_runeProbe_" .. stage] = true
	local parts = {}
	for probeId = 0, 7 do
		local okL, loc = pcall(GetRuneSpawnLocation, probeId)
		local okS, status = pcall(GetRuneStatus, probeId)
		local okT, runeType = pcall(GetRuneType, probeId)
		parts[#parts + 1] = string.format(
			"%d(%s):loc=%s st=%s ty=%s",
			probeId,
			RUNE_NAMES[probeId] or "-",
			(okL and loc ~= nil) and string.format("%.0f,%.0f", loc.x, loc.y) or "err",
			okS and tostring(status) or "err",
			okT and tostring(runeType) or "err"
		)
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.1f probe-%s %s %s",
			now,
			stage,
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			table.concat(parts, " ")
		)
	)
end
-- Water runes (2:00, 4:00): the bot API never reports them at the river spot (game 031, 4:02: the
-- top spot read "missing" though seen 2s before, the rune lying there), and only Valve's default
-- item mode picks them up, for a bot close by. So the ally closest to a river spot (within 2200,
-- not outnumbered there) walks to it from 8s before the spawn and holds it until 8s after.
-- The river gold at the horn too (game 031: OD stood on the bottom spot, laning pulled him to mid
-- 0.3s after the horn, the gold stayed; Valve's item mode took the top one only at 0:06, at 0.90).
-- After the spawn the hold desire is 0.35: above laning (0.27-0.30), below the item mode's 0.90,
-- so the item mode takes over as soon as it wants the rune.
local WATER_AT = { 0, 120, 240 }
local RIVER_HOLD_DESIRE = 0.35
-- #32, game 077 (1:58-2:15): Io stood on the bottom spot with the 2:00 water rune (type 7) up for about 11s, and
-- Valve's item mode never started (itemMode=false); at the horn it did take the top river gold (mode 21 at 0.90,
-- t=7.2), and Puck (hp 0.51) took the 2:00 rune 20s later through the item mode. Io was at full HP; whether the item
-- mode skips a water rune for a full hero, or skips a bot already on the spot, is unverified. For every water-walk
-- and river-bounty-return, note when the bot first stood on the spot and whether the item mode ever became active,
-- and print it at the end with the bot's HP / mana and the rune type:
--   [SHy-RUNE] water-walk-end|river-return-end why= spot= ... type= hp= mp= onSpot=before|after|never itemMode=
function RuneMode.NoteRiverWait(wait, dist, now)
	if wait.onSpotAt == nil and dist <= 200 then
		wait.onSpotAt = now
	end
	if bot:GetActiveMode() == BOT_MODE_ITEM then
		wait.itemMode = true
	end
end
function RuneMode.RiverWaitFields(wait, spawnAt)
	local okT, runeType = pcall(GetRuneType, wait.id)
	local onSpot = "never"
	if wait.onSpotAt ~= nil then
		onSpot = wait.onSpotAt < spawnAt and "before" or "after"
	end
	return string.format(
		"type=%s hp=%.2f mp=%.2f onSpot=%s itemMode=%s",
		tostring(okT and runeType),
		Fu.GetHP(bot),
		Fu.GetMP(bot),
		onSpot,
		wait.itemMode and "yes" or "no"
	)
end
function RuneMode.LogRiverWait(what, why, wait, dist)
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s %s why=%s spot=%d dist=%d status=%s %s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			what,
			why,
			wait.id,
			dist,
			StatusTag(RawGetRuneStatus(wait.id)),
			RuneMode.RiverWaitFields(wait, wait.t0)
		)
	)
end
-- A water spawn farther than this waits while the bot's lane is busy (RuneMode.LaneBusy).
RuneMode.WATER_LANE_NEAR = 1000
-- Visible enemy heroes' distances to loc (RuneRules.EnemyCloser).
function RuneMode.EnemyDistsTo(loc)
	local dists = {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() then
			dists[#dists + 1] = GetUnitToLocationDistance(enemy, loc)
		end
	end
	return dists
end
-- A laning core keeps its wave instead of a river rune walk while the wave is even (the laning mode pushes it; the
-- walk starts once RuneRules.WaveSafeToLeave reads it safe for RuneRules.FREE_CONFIRM s, still in the spawn window).
--   [SHy-RUNE] t= <hero> rune-prepush spot= spawn= wave=<lane read>   once per spawn.
function RuneMode.LogPrepush(spawnTime, id)
	if bot._runePrepushLogged == spawnTime then
		return
	end
	bot._runePrepushLogged = spawnTime
	local _, why = RuneMode.LaneBusyNow()
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s rune-prepush spot=%d spawn=%d wave=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			id,
			spawnTime,
			tostring(why)
		)
	)
end
-- The walk back to the lane after a river rune trip of a laning core (game 189: Sniper walked from the rune straight
-- into the mid river, where the enemy Sniper and his creeps stood). RuneRules.ReturnRoute: direct, or first to a point
-- RUNE_RETURN_BACK behind our front when the straight way passes the enemy laner or his wave. The detour walk holds at
-- RUNE_RETURN_DESIRE (above laning, ~0.3; below fights and retreat) until within RUNE_RETURN_NEAR of the point,
-- RUNE_RETURN_FOR s, or a hero hits the bot.
--   [SHy-RUNE] t= <hero> rune-return route=direct|detour why= dist= heroes= creeps= back=x,y   once per trip.
RuneMode.RUNE_RETURN_BACK = -700
RuneMode.RUNE_RETURN_DESIRE = 0.6
RuneMode.RUNE_RETURN_NEAR = 300
RuneMode.RUNE_RETURN_FOR = 10
RuneMode.RUNE_RETURN_FRONT_NEAR = 900
function RuneMode.StartLaneReturn(why)
	if not bot:IsAlive() or not Fu.IsInLaningPhase() or (Fu.GetPosition(bot) or 5) > 3 then
		return
	end
	local lane = bot:GetAssignedLane()
	local front = GetLaneFrontLocation(GetTeam(), lane, 0)
	if front == nil or GetUnitToLocationDistance(bot, front) < RuneMode.RUNE_RETURN_FRONT_NEAR then
		return
	end
	local heroes = {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() then
			local at = enemy:GetLocation()
			heroes[#heroes + 1] = { x = at.x, y = at.y, range = enemy:GetAttackRange() }
		end
	end
	local creeps = {}
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if
			creep ~= nil
			and creep:IsAlive()
			and string.find(creep:GetUnitName() or "", "guys", 1, true) ~= nil
			and GetUnitToLocationDistance(creep, front) <= 1500
		then
			local at = creep:GetLocation()
			creeps[#creeps + 1] = { x = at.x, y = at.y }
		end
	end
	local me = bot:GetLocation()
	local route = RuneRules.ReturnRoute({ x = me.x, y = me.y }, { x = front.x, y = front.y }, heroes, creeps)
	local back = GetLaneFrontLocation(GetTeam(), lane, RuneMode.RUNE_RETURN_BACK)
	if route == "detour" and back ~= nil then
		bot._laneReturn = { loc = back, t0 = DotaTime() }
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s rune-return route=%s why=%s dist=%d heroes=%d creeps=%d back=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			route,
			tostring(why),
			GetUnitToLocationDistance(bot, front),
			#heroes,
			#creeps,
			back ~= nil and string.format("%d,%d", back.x, back.y) or "-"
		)
	)
end
-- The detour's state: "walk", or nil when it ended (here) or none runs.
function RuneMode.LaneReturnStep()
	local ret = bot._laneReturn
	if ret == nil then
		return nil
	end
	local now = DotaTime()
	local why = nil
	if not bot:IsAlive() then
		why = "dead"
	elseif GetUnitToLocationDistance(bot, ret.loc) <= RuneMode.RUNE_RETURN_NEAR then
		why = "arrived"
	elseif now - ret.t0 > RuneMode.RUNE_RETURN_FOR then
		why = "time"
	elseif bot:WasRecentlyDamagedByAnyHero(1.0) then
		why = "hit"
	end
	if why ~= nil then
		bot._laneReturn = nil
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s rune-return-end why=%s took=%.1f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				now - ret.t0
			)
		)
		return nil
	end
	return "walk"
end
function RuneMode.WaterWalk()
	local now = DotaTime()
	local waterWalk = bot._waterWalk
	if waterWalk ~= nil then
		local walkDist = GetUnitToLocationDistance(bot, waterWalk.loc)
		RuneMode.NoteRiverWait(waterWalk, walkDist, now)
		if not bot:IsAlive() or now > waterWalk.t0 + 8 then
			bot._waterWalk = nil
			if now >= waterWalk.t0 then
				RuneMode.LogRiverWait("water-walk-end", bot:IsAlive() and "time" or "dead", waterWalk, walkDist)
			end
			pcall(RuneMode.StartLaneReturn, "time")
			return nil
		end
		if walkDist <= 200 then
			return now < waterWalk.t0 and "hold" or "near"
		end
		return "walk"
	end
	bot._waterDone = bot._waterDone or {}
	-- The team's own spot first (RuneRules.RiverSpotOrder): Radiant top, Dire bottom.
	local spotOrder = RuneRules.RiverSpotOrder(GetTeam() == TEAM_DIRE, RUNE_POWERUP_1, RUNE_POWERUP_2)
	for _, spawnTime in ipairs(WATER_AT) do
		if now >= spawnTime - 8 and now <= spawnTime + 4 then
			for _, id in ipairs(spotOrder) do
				local key = spawnTime .. ":" .. id
				local loc = GetRuneSpawnLocation(id)
				local allowed, skipWhy = false, nil
				if
					not bot._waterDone[key]
					-- Not the hero who just planted the early mid ward: he goes behind his T1 and to lane.
					and not (spawnTime == 0 and bot._earlyWardPlantedAt ~= nil)
					and GetUnitToLocationDistance(bot, loc) <= 2200
					and RuneMode.IsTheClosestAlly(bot, loc)
				then
					-- #32, game 102: at the horn only the own spot, and not while a ward trip runs (ward mode active).
					allowed, skipWhy =
						RuneRules.RiverWalkAllowed(spawnTime, id == spotOrder[1], bot:GetActiveMode() == BOT_MODE_WARD)
					-- Not off a wave that needs the bot (maintainer, game 165: "mid still leave creep wave to take water
					-- rune"; Phantom Assassin walked ~1900 to the 2:00 and 4:00 spots while lane-busy deferred every
					-- other rune trip): a spawn farther than RuneMode.WATER_LANE_NEAR waits on RuneMode.LaneBusy.
					-- Re-checked every think in the window, so the walk starts once the wave is cleared.
					if allowed and spawnTime > 0 then
						local spotDist = GetUnitToLocationDistance(bot, loc)
						-- A laning core asks for any spot farther than RuneRules.WAVE_SPOT_NEAR (game 189, 4:00:
						-- Sniper walked 825 to the spot under the old 1000 cut and the mid wave was lost), and not
						-- when an enemy hero is closer to the spot: he takes it, the walk only leaves the wave.
						local laningCore = Fu.IsInLaningPhase() and (Fu.GetPosition(bot) or 5) <= 3
						if laningCore and spotDist > RuneRules.WAVE_SPOT_NEAR then
							if RuneMode.LaneBusy() then
								allowed, skipWhy = false, "wave-even"
								RuneMode.LogPrepush(spawnTime, id)
							elseif RuneRules.EnemyCloser(spotDist, RuneMode.EnemyDistsTo(loc)) then
								allowed, skipWhy = false, "enemy-closer"
							end
						elseif spotDist > RuneMode.WATER_LANE_NEAR and RuneMode.LaneBusy() then
							allowed, skipWhy = false, "lane-busy"
						end
					end
					-- [SHy-RUNE] river-walk-skip why=not-own|ward-trip spot= dist= spawn= mode=: once per spawn, spot and bot.
					if not allowed and not bot._waterDone[key .. ":skip"] then
						bot._waterDone[key .. ":skip"] = true
						pcall(
							print,
							string.format(
								"[SHy-RUNE] t=%.0f %s river-walk-skip why=%s spot=%d dist=%d spawn=%d mode=%s",
								now,
								(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
								tostring(skipWhy),
								id,
								GetUnitToLocationDistance(bot, loc),
								spawnTime,
								ModeTag(bot:GetActiveMode())
							)
						)
					end
				end
				if
					allowed
					and #(Fu.GetEnemiesNearLoc(loc, 1000) or {}) <= #(Fu.GetAlliesNearLoc(loc, 1000) or {}) + 1
				then
					bot._waterDone[key] = true
					bot._waterWalk = { id = id, loc = loc, t0 = spawnTime }
					-- [SHy-RUNE] river-walk-pick spot= own=1|0 (the team's own spot) dist= spawn=: once per walk.
					pcall(
						print,
						string.format(
							"[SHy-RUNE] t=%.0f %s river-walk-pick spot=%d own=%d dist=%d spawn=%d",
							now,
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							id,
							id == spotOrder[1] and 1 or 0,
							GetUnitToLocationDistance(bot, loc),
							spawnTime
						)
					)
					return "walk"
				end
			end
		end
	end
	return nil
end
-- Spawn hold (RuneRules.SpawnHold, #32 game 064): one start line and one end line per spawn and bot.
--   [SHy-RUNE] river-spawn-hold spot= dist= since= status= mode=
--   [SHy-RUNE] river-spawn-hold-end why=on-spot|empty|contested|timeout|far|walk-end spot= dist= held= status= mode=
-- on-spot: within 300 after the spawn, where the 5s on-spot stay (river-item-stay) takes over; empty: the spot reads
-- missing (taken); contested: enemy heroes at the spot; timeout: not on the spot 3s after the spawn; far: more than
-- 600 from the spot inside the window (mode= names what took the bot); walk-end: the water walk ended (death, 8s after the spawn). The desire does
-- not depend on these lines: SpawnHold decides it on every think, the lines print once per spawn.
local function SpawnHoldLog(what, why, hold, dist)
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s %s%s spot=%d dist=%d %s=%.1f status=%s mode=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			what,
			why ~= nil and (" why=" .. why) or "",
			hold.id,
			dist,
			why ~= nil and "held" or "since",
			why ~= nil and DotaTime() - hold.at or DotaTime() - hold.t0,
			StatusTag(GetRuneStatus(hold.id)),
			ModeTag(bot:GetActiveMode())
		)
	)
end
local function SpawnHoldStart(waterWalk, dist)
	local hold = bot._spawnHold
	if hold ~= nil and hold.t0 == waterWalk.t0 and hold.id == waterWalk.id then
		return
	end
	if bot._spawnHoldDone == waterWalk.t0 .. ":" .. waterWalk.id then
		return
	end
	hold = { id = waterWalk.id, t0 = waterWalk.t0, loc = waterWalk.loc, at = DotaTime() }
	bot._spawnHold = hold
	bot._spawnHoldDone = waterWalk.t0 .. ":" .. waterWalk.id
	SpawnHoldLog("river-spawn-hold", nil, hold, dist)
end
local function SpawnHoldEnd(why)
	local hold = bot._spawnHold
	if hold == nil then
		return
	end
	bot._spawnHold = nil
	SpawnHoldLog("river-spawn-hold-end", why, hold, GetUnitToLocationDistance(bot, hold.loc))
end
-- The water walk's desire outside the spawn hold (RuneRules.RiverWalkDesire, #32 game 065): 0.6 for the team's
-- closest hero to the spot or one within 2000, else oldDesire. One line per walk, and again when the result changes:
--   [SHy-RUNE] river-walk-near spot= dist= rank= des= old=
local function RiverWalkDesire(waterWalk, dist, oldDesire)
	local rank = 1
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= bot and Fu.IsValidHero(member) and GetUnitToLocationDistance(member, waterWalk.loc) < dist then
			rank = rank + 1
		end
	end
	local desire = RuneRules.RiverWalkDesire(dist, rank, oldDesire)
	local key = waterWalk.t0 .. ":" .. waterWalk.id .. ":" .. string.format("%.2f", desire)
	if bot._riverWalkNearKey ~= key then
		bot._riverWalkNearKey = key
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s river-walk-near spot=%d dist=%d rank=%d des=%.2f old=%.2f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				waterWalk.id,
				dist,
				rank,
				desire,
				oldDesire
			)
		)
	end
	return desire
end
-- River gold / water rune left at a river spot after the hold ended (#32, game 062, 0:00): a fight started at the
-- top spot at the horn, Nature's Prophet stood 15 from the rune in attack mode (0.95), the water-walk hold ran out
-- 8s after the spawn, everyone left (no-best) and the rune lay there until 0:35-0:55. Bots can't pick it up
-- (UnpickableRiverRune below), Valve's item mode can, for a bot close by. So while a river spot shows a bounty or
-- water rune that our team sees right now (an unseen spot's status is stale: game 062 kept taken runes "up"), the
-- nearest bot in lane or farm mode within 1600, not hit by a hero, walks back and stands on the spot so the item
-- mode takes it. Gives up when the rune is gone, 60s after the spawn, after 6s on the spot with the rune still
-- reading up, or below 30% HP. Up to 3 tries per spawn (a fight in between ends a try, another can start after).
-- Desire while walking 0.70: the active mode reads ~1.1x its desire (game 062: `mode=rune/0.58 des=0.53`), and an
-- active farm mode read 0.66 (earth_spirit t=1289), so this must clear ~0.66; laning reads 0.27-0.30. Below attack
-- (0.95) and retreat. On the spot 0.60, as river-item-stay: Valve's item mode (0.90) beat that at the horn.
-- [SHy-RUNE] river-bounty-return (start) / river-return-end why= (result).
local RIVER_RETURN_WALK_DESIRE = 0.70
local RIVER_RETURN_HOLD_DESIRE = 0.60
local RIVER_RETURN_RANGE = 1600
local RIVER_RETURN_GIVE_UP = 60
local RIVER_RETURN_ON_SPOT = 6
local RIVER_RETURN_TRIES = 3
local RIVER_SPOT_RADIUS = 200
-- In vision: it reads available with a bounty or water type. Otherwise: the team saw it up in this spawn and no check
-- on the spot found it empty since (RuneRules.RiverLeftUp; game 213, the horn bounty the Dire left up while they
-- chased Io). [SHy-RUNE] river-memory spot= spawn= set|clear status= vis=: when the memory changes.
local function RiverRuneSeenUp(id, spawn)
	local okV, visible = pcall(IsLocationVisible, GetRuneSpawnLocation(id))
	visible = okV and visible == true
	local status = GetRuneStatus(id)
	local up = false
	if visible and status == RUNE_STATUS_AVAILABLE then
		local okT, runeType = pcall(GetRuneType, id)
		up = okT and (runeType == RUNE_BOUNTY or RUNE_WATER ~= nil and runeType == RUNE_WATER)
	end
	local key = RuneMode.CheckKey(id)
	local before = RuneRules.riverLeft[key]
	local known = RuneRules.RiverLeftUp(
		RuneRules.riverLeft,
		key,
		spawn,
		visible,
		up,
		RuneRules.CheckedEmpty(RuneRules.CheckThisCycle(RuneRules.runeChecks, key, spawn))
	)
	if RuneRules.riverLeft[key] ~= before then
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s river-memory spot=%d spawn=%d %s status=%s vis=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				id,
				spawn,
				RuneRules.riverLeft[key] ~= nil and "set" or "clear",
				StatusTag(status),
				visible and 1 or 0
			)
		)
	end
	return known, visible
end
local function FreeForRiverReturn(unit)
	local mode = unit:GetActiveMode()
	return (mode == BOT_MODE_LANING or mode == BOT_MODE_FARM)
		and not unit:WasRecentlyDamagedByAnyHero(2.0)
		and Fu.GetHP(unit) >= 0.4
end
local function RiverSpotContested(loc)
	local enemiesAtSpot = #(Fu.GetEnemiesNearLoc(loc, 900) or {})
	local alliesAtSpot = #(Fu.GetAlliesNearLoc(loc, 900) or {})
	if GetUnitToLocationDistance(bot, loc) > 900 then
		alliesAtSpot = alliesAtSpot + 1
	end
	return RuneRules.SpotContested(enemiesAtSpot, alliesAtSpot, bot:WasRecentlyDamagedByAnyHero(1.5))
end
-- Another ally is on it already: its own return for this spot and spawn, or standing on the spot in rune / item mode.
local function RiverReturnClaimed(id, spawn, loc)
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if Fu.IsValidHero(member) and member ~= bot then
			local claim = member._riverReturn
			if claim ~= nil and claim.id == id and claim.spawn == spawn then
				return true
			end
			local mode = member:GetActiveMode()
			if
				(mode == BOT_MODE_RUNE or mode == BOT_MODE_ITEM)
				and GetUnitToLocationDistance(member, loc) <= RIVER_SPOT_RADIUS + 100
			then
				return true
			end
		end
	end
	return false
end
local function EndRiverReturn(why)
	local riverReturn = bot._riverReturn
	bot._riverReturn = nil
	if riverReturn == nil then
		return
	end
	if why ~= "fight" and why ~= "hp" and why ~= "far" then
		bot._riverReturnDone = bot._riverReturnDone or {}
		bot._riverReturnDone[riverReturn.spawn .. ":" .. riverReturn.id] = RIVER_RETURN_TRIES
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s river-return-end why=%s spot=%d dist=%d took=%.0fs status=%s %s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			riverReturn.id,
			GetUnitToLocationDistance(bot, riverReturn.loc),
			DotaTime() - riverReturn.t0,
			StatusTag(GetRuneStatus(riverReturn.id)),
			RuneMode.RiverWaitFields(riverReturn, riverReturn.t0)
		)
	)
end
-- Returns "walk" / "near" while a return is on, nil otherwise.
function RuneMode.RiverBountyReturn()
	local now = DotaTime()
	local riverReturn = bot._riverReturn
	if riverReturn ~= nil then
		local dist = GetUnitToLocationDistance(bot, riverReturn.loc)
		RuneMode.NoteRiverWait(riverReturn, dist, now)
		-- Gone once a check on the spot found it empty or taken (the team record); a read from afar is not trusted.
		local knownUp = RiverRuneSeenUp(riverReturn.id, riverReturn.spawn)
		if not bot:IsAlive() then
			EndRiverReturn("dead")
		elseif not knownUp then
			EndRiverReturn("gone")
		elseif now > riverReturn.spawn + RIVER_RETURN_GIVE_UP then
			EndRiverReturn("timeout")
		elseif Fu.GetHP(bot) < 0.3 then
			EndRiverReturn("hp")
		elseif dist > RIVER_RETURN_RANGE + 800 then
			-- Another mode (a chase, a defend) took it far away.
			EndRiverReturn("far")
		elseif RiverSpotContested(riverReturn.loc) then
			EndRiverReturn("fight")
		elseif dist <= RIVER_SPOT_RADIUS then
			riverReturn.onSpotAt = riverReturn.onSpotAt or now
			if now - riverReturn.onSpotAt > RIVER_RETURN_ON_SPOT then
				EndRiverReturn("stale")
			else
				return "near"
			end
		else
			return "walk"
		end
		return nil
	end
	if now < 0 then
		return nil
	end
	local spawn = math.floor(now / RuneCycle(RUNE_POWERUP_1)) * RuneCycle(RUNE_POWERUP_1)
	if now > spawn + RIVER_RETURN_GIVE_UP then
		return nil
	end
	-- Every bot's sighting counts for the team's memory, a fighting one's too (it left the rune to fight); twice a
	-- second per bot, and a return starts on such a think.
	if now < (bot._riverSightAt or -999) then
		return nil
	end
	bot._riverSightAt = now + 0.5
	local knownUp = {}
	for _, id in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
		knownUp[id] = RiverRuneSeenUp(id, spawn)
	end
	if not FreeForRiverReturn(bot) then
		return nil
	end
	bot._riverReturnDone = bot._riverReturnDone or {}
	for _, id in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
		local key = spawn .. ":" .. id
		local loc = GetRuneSpawnLocation(id)
		local dist = GetUnitToLocationDistance(bot, loc)
		if
			(bot._riverReturnDone[key] or 0) < RIVER_RETURN_TRIES
			and dist <= RIVER_RETURN_RANGE
			and knownUp[id]
			and not RiverSpotContested(loc)
			and not RiverReturnClaimed(id, spawn, loc)
			-- After a release (RuneMode.RiverReleaseDesire) not while still on the spot (game 080, 0:09: Io's return
			-- started at dist 0 and held him there 7s more); walked off, the return may bring the bot back onto it.
			and not (RuneMode.Released(id, spawn) and dist <= RuneRules.RELEASE_RADIUS)
		then
			-- The nearest of the free allies (a fighting one closer to it doesn't count).
			local nearest = true
			for i = 1, 5 do
				local member = GetTeamMember(i)
				if
					Fu.IsValidHero(member)
					and member ~= bot
					and FreeForRiverReturn(member)
					and GetUnitToLocationDistance(member, loc) < dist
				then
					nearest = false
					break
				end
			end
			if nearest then
				bot._riverReturnDone[key] = (bot._riverReturnDone[key] or 0) + 1
				bot._riverReturn = { id = id, loc = loc, spawn = spawn, t0 = now }
				local okT, runeType = pcall(GetRuneType, id)
				pcall(
					print,
					string.format(
						"[SHy-RUNE] t=%.0f %s river-bounty-return spot=%d dist=%d type=%s since=%.0fs mode=%s try=%d from=%s",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						id,
						dist,
						tostring(okT and runeType),
						now - spawn,
						ModeTag(bot:GetActiveMode()),
						bot._riverReturnDone[key],
						IsLocationVisible(loc) and "vision" or "memory"
					)
				)
				return dist <= RIVER_SPOT_RADIUS and "near" or "walk"
			end
		end
	end
	return nil
end
-- Does Action_PickUpRune take a river bounty / water rune in 7.42? Games 015-025 said no (every id, at distance 0).
-- Once per spawn per bot, standing on a river spot (the horn water-hold or a river-bounty-return) with the rune
-- reading up: order the pick-up on the spot's id, and 1.5s later log whether the rune is gone. For those 1.5s rune
-- mode holds at RIVER_PICKUP_TRY_DESIRE (GetDesire) so Valve's item mode doesn't take the rune first and blur the
-- answer. The bot's gold doesn't show who took it (unverified who gets bounty gold), so worked=yes only when the rune
-- is gone, the item mode was never active in between and no other hero stood within 300 of it; worked=unsure when
-- one of those happened.
-- 0.92: above the item mode's 0.90 (game 031 log); ended early by a hero hit or an enemy hero at the spot.
-- Stops for the rest of the game after its first worked=no (game 063: worked=no in all 4 tries, 0:01-4:19), so the
-- probe doesn't keep the item mode off the spot for 1.5s every spawn. Per rune type (#32, game 077): the order takes
-- water runes (games 070-077: worked=yes type=7 in 7 of 10 tries, 2 unsure, 1 no; Sniper and Puck) but never a river
-- bounty (type 5, worked=no at every horn), and the horn bounty's worked=no stopped the 2:00 water try too. Io then
-- stood on the bottom spot with the water rune up and no pick-up order, and Valve's item mode didn't take it either.
local RIVER_PICKUP_TRY_DESIRE = 0.92
-- Where the order never took the rune (RuneRules.RiverOrderWorks: river bounties, anything at the bottom spot) or it
-- already failed for this rune type, the bot steps onto the spot and lets go at once, with no order
-- (RuneRules.RiverTryPlan, RuneMode.StartRiverYield): no 1.5s held above the item mode, no walk off the spot.
function RuneMode.RiverPickupTry(id, spawn)
	bot._riverPickupTried = bot._riverPickupTried or {}
	bot._riverYielded = bot._riverYielded or {}
	local key = spawn .. ":" .. id
	local okT, runeType = pcall(GetRuneType, id)
	local typeKey = tostring(okT and runeType)
	if
		bot._riverPickupTried[key]
		or bot._riverPickup ~= nil
		or bot._riverRelease ~= nil
		or GetRuneStatus(id) ~= RUNE_STATUS_AVAILABLE
	then
		return false
	end
	local stopped = bot._riverPickupNo ~= nil and bot._riverPickupNo[typeKey] == true
	local orderWorks = RuneRules.RiverOrderWorks(id, okT and runeType or nil, RUNE_POWERUP_1, RUNE_WATER)
	local spot = GetRuneSpawnLocation(id)
	local plan = RuneRules.RiverTryPlan(orderWorks, stopped, bot._riverYielded[key] == true)
	if plan == "yield" then
		bot._riverYielded[key] = true
		RuneMode.StartRiverYield(id, spawn, okT and runeType or nil, spot)
		return true
	elseif plan == "none" then
		return false
	end
	bot._riverPickupTried[key] = true
	bot._riverPickup = {
		id = id,
		at = DotaTime(),
		gold = bot:GetGold(),
		type = okT and runeType or nil,
		mode = bot:GetActiveMode(),
		itemMode = false,
		others = false,
		spawn = spawn,
		-- RuneMode.RiverPickupSample: what happened to the order (RuneRules.PickupSample).
		dist0 = GetUnitToLocationDistance(bot, spot),
		track = {},
	}
	bot:Action_PickUpRune(id)
	-- The action read in the same call as the order: does the engine take it at once? (unverified; the result line
	-- prints it as act0=)
	bot._riverPickup.act0 = ActTag(bot:GetCurrentActionType())
	return true
end
-- One sample of a running pick-up order (RuneRules.PickupSample), from GetDesire (RiverPickupCheck) and Think, so a
-- short pick-up action is seen too. On the first sample off the pick-up action it keeps what the bot was doing then
-- (queued orders, using / casting / channelling, the active ability, the last cast ordered); the result line prints it.
function RuneMode.RiverPickupSample()
	local pickup = bot._riverPickup
	if pickup == nil or pickup.track == nil then
		return
	end
	local now = DotaTime()
	local first = RuneRules.PickupSample(
		pickup.track,
		now - pickup.at,
		ActTag(bot:GetCurrentActionType()),
		GetUnitToLocationDistance(bot, GetRuneSpawnLocation(pickup.id))
	)
	if not first then
		return
	end
	local active = bot:GetCurrentActiveAbility()
	local lastCast = "-"
	if bot._lastCastAbility ~= nil and bot._lastCastAt ~= nil then
		local okName, lastName = pcall(function()
			return bot._lastCastAbility:GetName()
		end)
		lastCast = string.format("%s@%.1f", okName and tostring(lastName) or "?", now - bot._lastCastAt)
	end
	pickup.track.snapshot = string.format(
		"queued=%d using=%s casting=%s channel=%s active=%s last=%s",
		bot:NumQueuedActions(),
		tostring(bot:IsUsingAbility()),
		tostring(bot:IsCastingAbility()),
		tostring(bot:IsChanneling()),
		active ~= nil and not active:IsNull() and active:GetName() or "-",
		lastCast
	)
end
-- Has this bot let go of the rune at spot `id` of the spawn at `spawn` (RuneMode.RiverReleaseDesire)? The water
-- stay doesn't hold it there again for that spawn.
function RuneMode.Released(id, spawn)
	local done = bot._riverReleaseDone
	return done ~= nil and done[spawn .. ":" .. id] == true
end
-- A release (RuneRules.ReleaseStep) runs from GetDesire, so the timer and the result line run while another mode
-- (the item mode, laning) has the bot: 0 while it lasts (RELEASE_STEP_DESIRE while it walks back onto the spot first),
-- nil once it ended. [SHy-RUNE] river-release-end taken= stepped=.
function RuneMode.RiverReleaseDesire()
	local release = bot._riverRelease
	if release == nil then
		return nil
	end
	if bot:GetActiveMode() == BOT_MODE_ITEM then
		release.itemMode = true
	end
	local now = DotaTime()
	local step, taken = RuneRules.ReleaseStep(
		release,
		now,
		RawGetRuneStatus(release.id) == RUNE_STATUS_AVAILABLE,
		GetUnitToLocationDistance(bot, release.loc)
	)
	if step == "step" and bot:IsAlive() then
		-- Back onto the spot first (Think: river-step); a release from off the spot never got the rune.
		return RuneRules.RELEASE_STEP_DESIRE
	end
	if step == "hold" and bot:IsAlive() then
		return BOT_MODE_DESIRE_NONE
	end
	bot._riverRelease = nil
	-- A no-order release that didn't get the rune leaves the stay and the return on: the order runs after it
	-- (RuneRules.RiverTryPlan) while the bot is still on the spot.
	if taken or release.why ~= "no-order" then
		bot._riverReleaseDone = bot._riverReleaseDone or {}
		bot._riverReleaseDone[tostring(release.spawn) .. ":" .. release.id] = true
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.1f %s river-release-end why=%s spot=%d taken=%s held=%.1f stepped=%.1f itemMode=%s gold+=%d dist=%d mode=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			release.why or "pickup-failed",
			release.id,
			taken and "yes" or "no",
			now - release.t0,
			release.stepped or (release.step and now - (release.stepAt or now)) or 0,
			release.itemMode and "yes" or "no",
			bot:GetGold() - release.gold,
			GetUnitToLocationDistance(bot, release.loc),
			ModeTag(bot:GetActiveMode())
		)
	)
	return nil
end
local function OtherHeroAtSpot(loc)
	for _, list in ipairs({ UNIT_LIST_ALLIED_HEROES, UNIT_LIST_ENEMY_HEROES }) do
		for _, hero in pairs(GetUnitList(list) or {}) do
			if
				Fu.IsValidHero(hero)
				and hero ~= bot
				and not hero:IsIllusion()
				and GetUnitToLocationDistance(hero, loc) <= 300
			then
				return true
			end
		end
	end
	return false
end
-- Let go of a river rune at once, with no pick-up order (RuneRules.RiverTryPlan "yield"): desire 0 for YIELD_FOR
-- seconds (RuneMode.RiverReleaseDesire) so Valve's item mode can take it from the spot.
-- [SHy-RUNE] river-release why=no-order spot= type= dist= others= stopped= for=1s, then river-release-end why=no-order.
function RuneMode.StartRiverYield(id, spawn, runeType, spot)
	bot._riverRelease = {
		id = id,
		spawn = spawn,
		loc = spot,
		t0 = DotaTime(),
		gold = bot:GetGold(),
		itemMode = false,
		why = "no-order",
		duration = RuneRules.YIELD_FOR,
		step = GetUnitToLocationDistance(bot, spot) > RuneRules.RIVER_YIELD_RADIUS,
	}
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.1f %s river-release why=no-order spot=%d type=%s dist=%d others=%s stopped=%s since=%.1f for=%ds",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			id,
			tostring(runeType),
			GetUnitToLocationDistance(bot, spot),
			tostring(OtherHeroAtSpot(spot)),
			tostring(bot._riverPickupNo ~= nil and bot._riverPickupNo[tostring(runeType)] == true),
			DotaTime() - spawn,
			RuneRules.YIELD_FOR
		)
	)
end
function RuneMode.RiverPickupCheck()
	local pickup = bot._riverPickup
	if pickup == nil then
		return
	end
	if bot:GetActiveMode() == BOT_MODE_ITEM then
		pickup.itemMode = true
	end
	if not pickup.others and OtherHeroAtSpot(GetRuneSpawnLocation(pickup.id)) then
		pickup.others = true
	end
	-- pcall: an error here must not leave the try pending (no result line, no release, no later try).
	pcall(RuneMode.RiverPickupSample)
	if DotaTime() < pickup.at + 1.5 then
		return
	end
	bot._riverPickup = nil
	local track = pickup.track or {}
	local gone = RawGetRuneStatus(pickup.id) ~= RUNE_STATUS_AVAILABLE
	local worked = not gone and "no" or (pickup.itemMode or pickup.others) and "unsure" or "yes"
	if worked == "no" then
		bot._riverPickupNo = bot._riverPickupNo or {}
		bot._riverPickupNo[tostring(pickup.type)] = true
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.1f %s river-pickup-try id=%d worked=%s type=%s gold+=%d mode=%s itemMode=%s others=%s now=%s stop=%s"
				.. " act0=%s dist0=%d minDist=%d order=%s left=%s %s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			pickup.id,
			worked,
			tostring(pickup.type),
			bot:GetGold() - pickup.gold,
			ModeTag(pickup.mode),
			tostring(pickup.itemMode),
			tostring(pickup.others),
			ModeTag(bot:GetActiveMode()),
			worked == "no" and "yes" or "no",
			-- What became of the order (RuneMode.RiverPickupSample): the distance at the order and the closest after it,
			-- order=seen when a sample read the pick-up action (never: refused or replaced before the first sample), left=
			-- the first action off it and when, then the bot's state at that sample.
			tostring(pickup.act0),
			pickup.dist0 or -1,
			track.minDist or -1,
			track.sawPickup and "seen" or "never",
			track.leftAct ~= nil and string.format("%s@%.1f", track.leftAct, track.leftAt) or "-",
			track.snapshot or "queued=- using=- casting=- channel=- active=- last=-"
		)
	)
	-- After a failed order on the spot: let go for Valve's item mode (RuneMode.RiverReleaseDesire).
	local spot = GetRuneSpawnLocation(pickup.id)
	local spotDist = GetUnitToLocationDistance(bot, spot)
	if RuneRules.ReleaseStarts(worked, spotDist, not gone) then
		bot._riverRelease = {
			id = pickup.id,
			spawn = pickup.spawn,
			loc = spot,
			t0 = DotaTime(),
			gold = bot:GetGold(),
			itemMode = false,
			-- The order may have walked the bot off the spot (5 of 16 in games 081-085): back onto it first.
			step = spotDist > RuneRules.RIVER_YIELD_RADIUS,
		}
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.1f %s river-release why=pickup-failed spot=%d type=%s dist=%d others=%s for=%ds",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				pickup.id,
				tostring(pickup.type),
				spotDist,
				tostring(pickup.others),
				RuneRules.RELEASE_FOR
			)
		)
	end
end
-- Leftover rune (RuneRules.IsLeftover: available, type -1, spot in vision, 10s+ into its cycle; river or jungle).
-- One pick-up order (game 062: it took the rune every time), then stand on the spot with no orders for up to 3s so
-- Valve's item mode can take it (maintainer, game 063: "type -1 probably horn bounty rune (it's still there) so let
-- valve's item mode take it"), then give up on the spot for this spawn cycle. Driven from GetDesire, not Think:
-- once the item mode takes over, this mode's Think stops running, and the timer and result line must still run.
-- Desire 0.70 for the order and the walk onto the spot (clears an active farm mode, as river-bounty-return does),
-- 0.60 on the spot (below Valve's item mode's 0.90, as the horn hold). [SHy-RUNE] leftover-hold / leftover-result.
local LEFTOVER_TRY_DESIRE = 0.70
local LEFTOVER_HOLD_DESIRE = 0.60
local function EndLeftover(why)
	local hold = bot._leftover
	bot._leftover = nil
	if hold == nil then
		return
	end
	local now = DotaTime()
	-- The raw status, before the give-up mark: the wrapper reads missing once it is set (game 063, 30:49: a
	-- `pickup-result taken=yes status=2` 0.2s after `stale-status` was the wrapper, not a pick-up).
	local taken = RawGetRuneStatus(hold.id) ~= RUNE_STATUS_AVAILABLE
	bot._leftoverDone = bot._leftoverDone or {}
	if why ~= "typed" then
		bot._leftoverDone[hold.id] = hold.cycle
	end
	if not taken and (why == "held" or why == "timeout") then
		-- Reads missing for every rule in this file until the next spawn (GetRuneStatus above).
		bot._staleCycle = bot._staleCycle or {}
		bot._staleCycle[hold.id] = hold.cycle
	elseif not taken and why == "fight" then
		RuneMode.SkipRune(hold.id, 20)
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s leftover-result spot=%d taken=%s why=%s held=%.1f itemMode=%s gold=%d dist=%d near=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			hold.id,
			taken and "yes" or "no",
			why,
			RuneRules.HeldFor(hold, now),
			hold.itemMode and "yes" or "no",
			bot:GetGold() - hold.gold,
			GetUnitToLocationDistance(bot, hold.loc),
			hold.nearTake and "yes" or "no"
		)
	)
	if taken then
		pcall(RuneMode.StartLaneReturn, "leftover")
	end
end
-- From the pick-up branch of Think, on the spot (within 130) of a rune RuneRules.IsLeftover says is a leftover.
function RuneMode.LeftoverStart(id, loc, runeType, dist)
	local now = DotaTime()
	local cycle = RuneCycle(id)
	bot._leftover = {
		id = id,
		loc = loc,
		t0 = now,
		cycle = math.floor(now / cycle),
		gold = bot:GetGold(),
		phase = "try",
		itemMode = false,
	}
	bot._runePickTry = nil
	bot._runePickupAt = now
	bot:Action_PickUpRune(id)
	local okS, seen = pcall(GetRuneTimeSinceSeen, id)
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s leftover-hold spot=%d type=%s since=%.0f dist=%d seen=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			id,
			tostring(runeType),
			now % cycle,
			dist,
			okS and type(seen) == "number" and string.format("%.0f", seen) or "?"
		)
	)
end
-- The hold's desire while it is on, nil once it ended (the end writes the result line).
function RuneMode.LeftoverDesire()
	local hold = bot._leftover
	if hold == nil then
		return nil
	end
	if not bot:IsAlive() then
		EndLeftover("dead")
		return nil
	end
	if bot:GetActiveMode() == BOT_MODE_ITEM then
		hold.itemMode = true
	end
	local okT, runeType = pcall(GetRuneType, hold.id)
	local typed = okT and runeType ~= nil and runeType ~= -1 and not (RUNE_INVALID ~= nil and runeType == RUNE_INVALID)
	local phase, why = RuneRules.LeftoverStep(
		hold,
		DotaTime(),
		GetUnitToLocationDistance(bot, hold.loc),
		RawGetRuneStatus(hold.id) == RUNE_STATUS_AVAILABLE,
		typed,
		RiverSpotContested(hold.loc) or Fu.GetHP(bot) < 0.3
	)
	if phase == "end" then
		EndLeftover(why)
		return nil
	end
	hold.phase = phase
	-- A Roshan near take (RuneRules.RoshanNearTake) on this spot: the order and the walk keep its 0.98, or the call
	-- (0.96) takes the bot off the spot before the order lands (game 099: the power rune read type -1, so the take
	-- ends here). The stand ("hold") stays at 0.60: it is for Valve's item mode.
	-- Once the stand starts the latch is dropped: a 0.60 stand loses to the call, and a 0.98 walk back would bring her
	-- onto the spot again every time (a new flip).
	if RuneRules.NearLatchLive(bot._roshNearTake, hold.id, DotaTime()) then
		if phase == "hold" then
			bot._roshNearTake = nil
		else
			hold.nearTake = true
			return RuneRules.ROSHAN_NEAR_DESIRE
		end
	end
	return phase == "hold" and LEFTOVER_HOLD_DESIRE or LEFTOVER_TRY_DESIRE
end
-- [SHy-RUNE] spots b1= b2= p1= p2=: where GetRuneSpawnLocation puts the four rune spots, once per team at the first
-- think (#32, game 078: from the logged distances the API's bounty 2 is near 550,-4650; the next game compares it
-- with where the runes really spawn).
function RuneMode.LogSpots()
	if RuneMode._spotsLogged or not IsTeamLogger() then
		return
	end
	RuneMode._spotsLogged = true
	local parts = {}
	for _, pair in ipairs({
		{ "b1", RUNE_BOUNTY_1 },
		{ "b2", RUNE_BOUNTY_2 },
		{ "p1", RUNE_POWERUP_1 },
		{ "p2", RUNE_POWERUP_2 },
	}) do
		local okL, loc = pcall(GetRuneSpawnLocation, pair[2])
		parts[#parts + 1] = pair[1]
			.. "="
			.. ((okL and loc ~= nil) and string.format("%.0f,%.0f", loc.x, loc.y) or "err")
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s spots team=%s %s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			table.concat(parts, " ")
		)
	)
end
function RuneMode.RuneWatch()
	local now = DotaTime()
	if now < 0 or now < (RuneMode._runeWatchAt or -999) or not IsTeamLogger() then
		return
	end
	RuneMode._runeWatchAt = now + 20
	local parts = {}
	for _, id in ipairs(runeIds) do
		local loc = GetRuneSpawnLocation(id)
		local okT, rType = pcall(GetRuneType, id)
		local okS, seen = pcall(GetRuneTimeSinceSeen, id)
		local okV, vis = pcall(IsLocationVisible, loc)
		local best, bestD = nil, math.huge
		for i = 1, 5 do
			local member = GetTeamMember(i)
			if member ~= nil and member:IsAlive() then
				local distance = GetUnitToLocationDistance(member, loc)
				if distance < bestD then
					best, bestD = member, distance
				end
			end
		end
		parts[#parts + 1] = string.format(
			"%s:%s/t%s/seen%s/vis%s/near=%s:%d:%s",
			RuneTag(id),
			StatusTag(GetRuneStatus(id)),
			tostring(okT and rType),
			okS and type(seen) == "number" and string.format("%.0f", seen) or "?",
			okV and vis and "1" or "0",
			best ~= nil and (string.gsub(best:GetUnitName(), "npc_dota_hero_", "")) or "-",
			math.floor(bestD),
			best ~= nil and ModeTag(best:GetActiveMode()) or "-"
		)
		if IsRiverRune(id) and bestD <= 1200 then
			pcall(LogRuneSpot, id, "watch")
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f watch %s %s",
			now,
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			table.concat(parts, " ")
		)
	)
end
-- River gold id test (user call): on the gold, try rune ids 0-7 with Action_PickUpRune, then with
-- ActionPush_PickUpRune, 0.4s each, and log the one after which his gold jumps by 30+. Sticky:
-- once started it holds rune mode and the bot at the gold until all 16 tries are done or 0:15
-- (game 024: other rune rules pulled the testers off after 3-4 tries, no result).
function RuneMode.GoldCycleStep()
	local goldCycle = bot._goldCycle
	if goldCycle == nil then
		return false
	end
	local now = DotaTime()
	local function finish(msg)
		pcall(print, msg)
		bot._goldCycle = nil
		bot._goldCycleDone = true
	end
	local gained = bot:GetGold() - goldCycle.g0
	if gained >= 30 and goldCycle.last ~= nil then
		finish(
			string.format(
				"[SHy-RUNE] %s t=%.1f river-gold PICKED spot=%s id=%d order=%s gold+%d",
				HeroTag(),
				now,
				tostring(goldCycle.spot),
				goldCycle.last.id,
				goldCycle.last.push and "ActionPush_PickUpRune" or "Action_PickUpRune",
				gained
			)
		)
		return false
	end
	if now >= 15 or not bot:IsAlive() then
		finish(
			string.format(
				"[SHy-RUNE] %s t=%.1f river-gold test cut at try %d (time or death)",
				HeroTag(),
				now,
				goldCycle.k
			)
		)
		return false
	end
	if GetUnitToLocationDistance(bot, goldCycle.gold) > 40 then
		bot:Action_MoveToLocation(goldCycle.gold)
		doing("river-gold-ids")
		return true
	end
	if now - goldCycle.at < 0.4 then
		doing("river-gold-ids")
		return true
	end
	if goldCycle.k >= 16 then
		finish(
			string.format(
				"[SHy-RUNE] %s t=%.1f river-gold tried ids 0-7 x2 at spot=%s, no gold",
				HeroTag(),
				now,
				tostring(goldCycle.spot)
			)
		)
		return false
	end
	local id = goldCycle.k % 8
	local push = goldCycle.k >= 8
	goldCycle.k = goldCycle.k + 1
	goldCycle.at = now
	goldCycle.g0 = bot:GetGold()
	goldCycle.last = { id = id, push = push }
	bot._runePickupAt = now
	pcall(function()
		if push then
			bot:ActionPush_PickUpRune(id)
		else
			bot:Action_PickUpRune(id)
		end
	end)
	doing("river-gold-ids")
	return true
end
function GetDesire()
	pcall(RuneMode.LogSpots)
	pcall(RuneMode.RuneWatch)
	pcall(RuneMode.RiverPickupCheck)
	if bot._goldCycle ~= nil and DotaTime() < 15 then
		runeWhy = "river-gold-test"
		return BOT_MODE_DESIRE_ABSOLUTE + 0.05
	end
	if ShouldSkipBotThink(GetBot()) then
		runeWhy = "skip"
		RuneMode.RuneDbg(0)
		return 0
	end
	-- The pick-up try (RuneMode.RiverPickupTry): hold rune mode above the item mode for its 1.5s, unless a hero hits
	-- the bot or an enemy hero is at the spot.
	local pickup = bot._riverPickup
	if pickup ~= nil and DotaTime() < pickup.at + 1.5 and GetRuneStatus(pickup.id) == RUNE_STATUS_AVAILABLE then
		local spot = GetRuneSpawnLocation(pickup.id)
		if
			GetUnitToLocationDistance(bot, spot) <= 300
			and not bot:WasRecentlyDamagedByAnyHero(1.5)
			and #(Fu.GetEnemiesNearLoc(spot, 900) or {}) == 0
		then
			runeWhy = "river-pickup-try"
			RuneMode.RuneDbg(RIVER_PICKUP_TRY_DESIRE)
			return RIVER_PICKUP_TRY_DESIRE
		end
	end
	-- A release after a failed pick-up order (RuneMode.RiverReleaseDesire): before GetDesireRaw, so neither the water
	-- stay nor the bounty return holds the bot on the rune meanwhile.
	if bot._riverRelease ~= nil then
		local okR, releaseDesire = pcall(RuneMode.RiverReleaseDesire)
		if not okR then
			bot._riverRelease = nil
		elseif releaseDesire ~= nil then
			runeWhy = releaseDesire > 0 and "river-step" or "river-release"
			RuneMode.RuneDbg(releaseDesire)
			return releaseDesire
		end
	end
	-- A leftover-rune hold (RuneMode.LeftoverDesire): before GetDesireRaw, so no other rune rule (the bounty
	-- passing's 0.97 from #99 included) lifts the bot above the item mode while it stands on the spot.
	if bot._leftover ~= nil then
		local okL, leftoverDesire = pcall(RuneMode.LeftoverDesire)
		if not okL then
			bot._leftover = nil
		elseif leftoverDesire ~= nil then
			runeWhy = "leftover-" .. tostring(bot._leftover and bot._leftover.phase)
			RuneMode.RuneDbg(leftoverDesire)
			return leftoverDesire
		end
	end
	local desire = RuneMode.ClaimYield(GetDesireRaw())
	RuneMode.RuneDbg(desire)
	return desire
end
-- No rune while the bot walks to a creep wave at our tower (#333, game 245 t=1185: Techies left the claim's walk at 0.60
-- for a bounty at 0.97). Only a claim with inTime=tower, until the bot is at the wave (wave_watch.lua WalkClaim).
-- [SHy-RUNE] claim-yield: the rune would have won over the active mode; at most every 5s per bot.
function RuneMode.ClaimYield(desire)
	if (desire or 0) <= 0 then
		return desire
	end
	local ok, claim, dist = pcall(require(GetScriptDirectory() .. "/lib/systems/wave_watch").WalkClaim, bot)
	if not ok or claim == nil then
		return desire
	end
	if desire > bot:GetActiveModeDesire() and DotaTime() >= (bot._runeClaimYieldLogAt or -999) then
		bot._runeClaimYieldLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s claim-yield lane=%s was=%.2f why=%s dist=%d age=%.0f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(claim.lane),
				desire,
				tostring(runeWhy),
				math.floor(dist),
				DotaTime() - claim.at
			)
		)
	end
	runeWhy = "wave-claim"
	bot._mapObjKind, bot._mapObjLoc = nil, nil
	return 0
end
-- Another Meepo body with an enemy hero within 1200 that took hero damage in the last 3s.
function RuneMode.MeepoBodyInFight()
	for _, meepo in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			meepo ~= bot
			and Fu.IsValidHero(meepo)
			and meepo:GetUnitName() == "npc_dota_hero_meepo"
			and meepo:WasRecentlyDamagedByAnyHero(3.0)
			and #(meepo:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) >= 1
		then
			return meepo
		end
	end
	return nil
end
function GetDesireRaw()
	pcall(CheckPickupResult)
	bot._passWhy = "not-reached"
	RuneMode.InitRune()
	bot._mapObjKind = nil
	bot._mapObjLoc = nil
	hasBottle = bot:FindItemSlot("item_bottle") >= 0
	hpRatio = Fu.GetHP(bot)
	mpRatio = Fu.GetMP(bot)
	botPosition = Fu.GetPosition(bot)
	activeMode = bot:GetActiveMode()
	activeModeDesire = bot:GetActiveModeDesire()
	assignedLane = bot:GetAssignedLane()
	nearbyAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}
	nearbyEnemies = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}
	-- The team's rune check record (RuneMode.NoteRuneChecks): any bot passing within 150 of a spot notes it.
	pcall(RuneMode.NoteRuneChecks)
	if bot:IsInvulnerable() and hpRatio > 0.9 and bot:DistanceFromFountain() < 500 then
		return give(BOT_MODE_DESIRE_ABSOLUTE, "fountain")
	end
	-- Meepo: no rune / lotus / wisdom trip while another body is fighting (losing one body kills
	-- them all). Game 037, 24:09: one body was in rune mode at (-7802,642) while another died.
	if bot:GetUnitName() == "npc_dota_hero_meepo" and RuneMode.ClosestAvailableRune(300) == nil then
		local fightBody = RuneMode.MeepoBodyInFight()
		if fightBody ~= nil then
			if DotaTime() >= (bot._meepoRuneSkipLogAt or -999) then
				bot._meepoRuneSkipLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-MEEPO] t=%.0f %s rune-skip body-in-fight dist=%d",
						DotaTime(),
						Fu.IsMeepoClone(bot) and "clone" or "main",
						GetUnitToUnitDistance(bot, fightBody)
					)
				)
			end
			return give(BOT_MODE_DESIRE_NONE, "meepo-fight")
		end
	end
	do
		local okW, waterState = pcall(RuneMode.WaterWalk)
		if bot._spawnHold ~= nil and (bot._waterWalk == nil or bot._waterWalk.t0 ~= bot._spawnHold.t0) then
			SpawnHoldEnd("walk-end")
		end
		if okW and waterState ~= nil and bot._waterWalk ~= nil then
			-- Game 043, 0:00: Ringmaster walked onto the top spot where Pudge, Meepo and Rubick stood (n=3/1), lost
			-- HP before the horn, and the 5s stay held him there (0.69 -> 0.40). Not into more enemy heroes than
			-- ours at the spot, and not while heroes hit us.
			local spot = bot._waterWalk.loc
			local enemiesAtSpot = #(Fu.GetEnemiesNearLoc(spot, 900) or {})
			local alliesAtSpot = #(Fu.GetAlliesNearLoc(spot, 900) or {})
			if GetUnitToLocationDistance(bot, spot) > 900 then
				alliesAtSpot = alliesAtSpot + 1
			end
			-- A hit counts only when our side is not ahead at the spot (RuneRules.SpotContested, game 213).
			local hitByHero = bot:WasRecentlyDamagedByAnyHero(1.5)
			if RuneRules.SpotContested(enemiesAtSpot, alliesAtSpot, hitByHero) then
				if DotaTime() >= (bot._waterContestLogAt or -999) then
					bot._waterContestLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-RUNE] t=%.0f %s water-skip why=contested enemies=%d allies=%d margin=%d hit=%s hp=%.2f",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							enemiesAtSpot,
							alliesAtSpot,
							enemiesAtSpot - alliesAtSpot,
							tostring(hitByHero),
							Fu.GetHP(bot)
						)
					)
				end
				SpawnHoldEnd("contested")
				return give(BOT_MODE_DESIRE_NONE, "water-contested")
			end
			-- #32, game 064 (2:00): the walk desire (BOT_MODE_DESIRE_HIGH before the spawn, 0.35 after it) lost to
			-- laning (0.54-0.56) with Puck 475 from the spot at the spawn. Within 600 of the spot, from 2s before
			-- the spawn to 3s after it, the walk holds at 0.6 (RuneRules.SpawnHold); on the spot after the spawn the
			-- 5s stay below takes over.
			local spotDist = GetUnitToLocationDistance(bot, spot)
			local sinceSpawnNow = DotaTime() - bot._waterWalk.t0
			local spawnHold = RuneRules.SpawnHold(sinceSpawnNow, spotDist)
			if DotaTime() < bot._waterWalk.t0 then
				if spawnHold then
					SpawnHoldStart(bot._waterWalk, spotDist)
					return give(RuneRules.SPAWN_HOLD_DESIRE, "river-spawn-hold")
				end
				SpawnHoldEnd("far")
				-- Game 065 (t=112.7, 232.3): Puck's pre-spawn walk at 0.53 lost to laning (0.56), 1846-2188 away.
				return give(RiverWalkDesire(bot._waterWalk, spotDist, BOT_MODE_DESIRE_HIGH), "water-" .. waterState)
			end
			-- Bots can't pick a water rune up themselves (see UnpickableRiverRune: every pickup order failed);
			-- Valve's item mode does it while the bot stands there. Game 040, 4:00: the item mode took over for 1s,
			-- then laning (0.56) beat the 0.35 hold and Meepo walked off with the rune still there. For the first
			-- 5s after the spawn, standing on it holds at 0.6 (above laning, below fights and retreat).
			local sinceSpawn = DotaTime() - bot._waterWalk.t0
			-- Not on an empty spot (game 045, 0:08: Viper stood idle on the bottom spot reading missing until the stay
			-- ran out). After 1s on it, a spot that reads missing ends the stay.
			local spotEmpty = sinceSpawn >= 1 and RawGetRuneStatus(bot._waterWalk.id) == RUNE_STATUS_MISSING
			if spotEmpty and bot._waterEmptyLogged ~= bot._waterWalk.t0 then
				bot._waterEmptyLogged = bot._waterWalk.t0
				pcall(
					print,
					string.format(
						"[SHy-RUNE] t=%.0f %s water-stay-end why=empty spot=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						bot._waterWalk.id
					)
				)
			end
			if spotEmpty then
				SpawnHoldEnd("empty")
				-- The trip is over: end it now and walk back to the lane (RuneMode.StartLaneReturn).
				local emptyWalk = bot._waterWalk
				bot._waterWalk = nil
				RuneMode.LogRiverWait("water-walk-end", "empty", emptyWalk, spotDist)
				pcall(RuneMode.StartLaneReturn, "empty")
				return give(BOT_MODE_DESIRE_NONE, "water-empty")
			end
			-- Not after a release (a failed pick-up order let go of this spawn's rune, RuneMode.RiverReleaseDesire).
			if sinceSpawn <= 5 and spotDist <= 300 and not RuneMode.Released(bot._waterWalk.id, bot._waterWalk.t0) then
				SpawnHoldEnd("on-spot")
				if bot._waterStayLogged ~= bot._waterWalk.t0 then
					bot._waterStayLogged = bot._waterWalk.t0
					pcall(
						print,
						string.format(
							"[SHy-RUNE] t=%.0f %s water-stay spot=%d for=5s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							bot._waterWalk.id
						)
					)
				end
				return give(0.6, "river-item-stay")
			end
			if spawnHold then
				SpawnHoldStart(bot._waterWalk, spotDist)
				return give(RuneRules.SPAWN_HOLD_DESIRE, "river-spawn-hold")
			end
			SpawnHoldEnd(sinceSpawnNow > RuneRules.SPAWN_HOLD_FOR and "timeout" or "far")
			-- Still walking to the spot after the spawn (game 065, t=120.3: Puck 2211 away at 0.35): the team's
			-- closest hero, or one within 2000, keeps walking at 0.6. On the spot after the 5s stay: the old 0.35.
			if spotDist > 300 then
				return give(RiverWalkDesire(bot._waterWalk, spotDist, RIVER_HOLD_DESIRE), "river-item-" .. waterState)
			end
			return give(RIVER_HOLD_DESIRE, "river-item-" .. waterState)
		end
	end
	-- The walk back to the lane around the enemy laner after a river rune trip (RuneMode.StartLaneReturn).
	do
		local okL, laneReturn = pcall(RuneMode.LaneReturnStep)
		if okL and laneReturn ~= nil then
			return give(RuneMode.RUNE_RETURN_DESIRE, "lane-return")
		end
	end
	-- Back to a river rune left after the hold (RuneMode.RiverBountyReturn); before the lane-busy defer below.
	do
		local okR, returnState = pcall(RuneMode.RiverBountyReturn)
		if okR and returnState ~= nil and bot._riverReturn ~= nil then
			return give(
				returnState == "near" and RIVER_RETURN_HOLD_DESIRE or RIVER_RETURN_WALK_DESIRE,
				"river-bounty-return-" .. returnState
			)
		end
	end
	-- A walk to a river spot that turned to a missing read before anyone checked it (RuneMode.SpotCheckDesire).
	do
		local okS, checkDesire = pcall(RuneMode.SpotCheckDesire)
		if okS and checkDesire ~= nil then
			return give(checkDesire, "spot-check")
		end
	end
	-- The mid's even-minute power-rune check (RuneMode.PowerCheckDesire): before the lane-busy defer below.
	do
		local okP, powerDesire = pcall(RuneMode.PowerCheckDesire)
		if okP and powerDesire ~= nil then
			return give(powerDesire, "power-window")
		end
	end
	-- Laning first (user call): while the bot's lane needs it, runes, lotus pools and wisdom
	-- shrines wait unless one is within 500. Re-checked every think, so a deferred spot is taken
	-- once the lane is pushed or empty and the spot is near.
	local laneBusy = RuneMode.LaneBusy()
	-- The lane support contests his side's lotus pool while laning (map_objectives
	-- IsLotusContester): the lane-busy hold does not stop his lotus trip. Nor does it stop a bot in the middle of its
	-- stand in a pool (MapObjectives.LotusStandHoldsLane, game 242: Bloodseeker left after one lotus of stock=3); the
	-- lane hold below still applies when the lotus desire comes back 0.
	local lotusContest = false
	if laneBusy then
		local okC, isContester = pcall(function()
			local MapObj = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
			return MapObj.IsLotusContester(bot) or MapObj.LotusStandHoldsLane(bot)
		end)
		lotusContest = okC and isContester == true
	end
	if laneBusy and DotaTime() >= 15 and not lotusContest then
		local closeRune = RuneMode.ClosestAvailableRune(500)
		if closeRune == nil then
			RuneMode.NoteLaneDefer()
			return give(BOT_MODE_DESIRE_NONE, "lane-busy")
		end
	end
	-- Before the fight bailouts. An enemy near the pool was returning NONE and lotus never started.
	do
		local MapObj = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
		local desire, loc, kind = MapObj.ConsiderObjectiveDesire(bot)
		if
			laneBusy
			and loc ~= nil
			and GetUnitToLocationDistance(bot, loc) > 500
			and not (lotusContest and kind == "lotus")
		then
			desire = 0
		end
		-- A rune within 1000 that reads available (its spot in vision) beats a lotus or wisdom
		-- walk; standing beside the pool as it spawns (absolute desire) still wins. Game 021,
		-- 8:24-8:43: Disruptor was heading for the bottom jungle bounty and turned off to walk
		-- to the bottom lotus pool 17-28s before its spawn.
		local nearRune = RuneMode.ClosestAvailableRune(1000)
		if
			nearRune ~= nil
			and GetRuneStatus(nearRune) == RUNE_STATUS_AVAILABLE
			and desire < BOT_MODE_DESIRE_ABSOLUTE
		then
			desire = 0
		end
		if desire > 0 and loc ~= nil and kind ~= nil then
			bot._mapObjKind = kind
			bot._mapObjLoc = loc
			return give(desire, "mapobj-" .. tostring(kind))
		end
		-- The contester with no lotus trip now: the lane hold applies as usual.
		if lotusContest and DotaTime() >= 15 and RuneMode.ClosestAvailableRune(500) == nil then
			RuneMode.NoteLaneDefer()
			return give(BOT_MODE_DESIRE_NONE, "lane-busy")
		end
	end
	if DotaTime() > 0 and #nearbyEnemies > 0 then
		if #nearbyEnemies > #nearbyAllies then
			return give(BOT_MODE_DESIRE_NONE, "outnumbered")
		end
		if bot:WasRecentlyDamagedByAnyHero(2.0) and hpRatio < 0.4 then
			return give(BOT_MODE_DESIRE_NONE, "hurt")
		end
	end
	-- A rune underfoot still beats a leftover fight. Farther than the bank, lotus and wisdom win.
	local runeId, runeDist = RuneMode.ClosestAvailableRune(400)
	if runeId ~= nil and not RuneMode.IsTheClosestAlly(bot, GetRuneSpawnLocation(runeId)) then
		runeId = nil
	end
	local dying = hpRatio < 0.25 and #nearbyEnemies > 0 and bot:WasRecentlyDamagedByAnyHero(1.2)
	if
		runeId ~= nil
		and not dying
		and not RuneMode.SidelaneSkipsRiver(runeId, runeDist)
		and not RuneMode.SkipSecondLaningRune(runeId)
	then
		local runeInfo = bot.rune.normal
		runeInfo.location = runeId
		runeInfo.distance = runeDist
		runeInfo.status = RUNE_STATUS_AVAILABLE
		runeInfo.type = GetRuneType(runeId)
		-- ABSOLUTE + 0.02 is 0.72 and loses to a Roshan call (0.96 / 0.97). A power rune within a
		-- second's walk is taken anyway (game 092: Shadow Fiend at 139 stayed in Roshan mode).
		local takeDesire = BOT_MODE_DESIRE_ABSOLUTE + 0.02
		local nearDesire, nearLatch = RuneRules.RoshanNearTake(
			bot:GetActiveMode() == BOT_MODE_ROSHAN,
			RuneRules.TakeDuringRoshan(runeDist, RuneMode.PowerForRoshan(runeId)),
			bot._roshNearTake,
			runeId,
			DotaTime()
		)
		if nearDesire ~= nil then
			takeDesire = math.max(takeDesire, nearDesire)
			bot._roshNearTake = nearLatch
			RuneMode.LogRoshanNearTake(runeId, runeDist)
		end
		-- The passing grab's desire carries into the last 400 (RuneRules.GrantTake, game 099 Spirit Breaker), unless
		-- the bot is low or a hero hits it (the passing grab's own exits).
		local held = RuneRules.HeldTake(bot._passHold, runeId, DotaTime())
		if held ~= nil and held > takeDesire and hpRatio >= 0.35 and not bot:WasRecentlyDamagedByAnyHero(1.5) then
			local holdKey = runeId .. ":" .. math.floor(DotaTime() / RuneCycle(runeId))
			if bot._passHoldLogKey ~= holdKey then
				bot._passHoldLogKey = holdKey
				pcall(
					print,
					string.format(
						"[SHy-RUNE] t=%.0f %s take-hold spot=%d type=%s dist=%d des=%.2f was=%.2f mode=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						runeId,
						tostring(runeInfo.type),
						runeDist,
						held,
						takeDesire,
						ModeTag(bot:GetActiveMode())
					)
				)
			end
			takeDesire = held
		end
		return give(takeDesire, "underfoot")
	end
	-- A leftover bounty sits beside the spawn, not on a second rune id. Stay and walk the ring.
	local sweepDesire = RuneMode.BountySweepDesire()
	if sweepDesire ~= nil then
		return give(sweepDesire, "bounty-sweep")
	end
	-- Passing by (user call): a bounty rune that reads available (the spot is in vision) within
	-- 1000, in any phase and before the pushing / defending gates, when no ally is closer to it
	-- and no enemy is closer or about to take it. Laning used to need it within 500, and after
	-- laning it had to be the "best" rune and the bot not pushing or defending.
	-- Not while enemy heroes are at our Ancient (that exit now comes after this grab).
	-- bot._passWhy: why the grab didn't fire, for the powerrune-near-skip line (game 066 printed `why=too-far` for a
	-- rune 357 away: that was the last rule below, not the reason).
	bot._passWhy = "-"
	if dying or hpRatio < 0.35 then
		bot._passWhy = "hp"
	elseif Fu.Utils.CountEnemyHeroesNear(GetAncient(GetTeam()):GetLocation(), 3200) > 0 then
		bot._passWhy = "ancient"
	else
		-- Power runes too (user call), with the laning rules for who takes the river runes.
		for _, id in ipairs({ RUNE_BOUNTY_1, RUNE_BOUNTY_2, RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
			if GetRuneStatus(id) == RUNE_STATUS_AVAILABLE then
				local loc = GetRuneSpawnLocation(id)
				local mine = GetUnitToLocationDistance(bot, loc)
				local riverOk = not IsRiverRune(id)
					or not (RuneMode.SidelaneSkipsRiver(id, mine) or RuneMode.SkipSecondLaningRune(id))
				if mine > 1000 then
					-- not passing
				elseif not riverOk then
					bot._passWhy = "river-rule"
				elseif RuneMode.RuneSkipped(id) then
					bot._passWhy = "skipped"
				elseif RuneMode.IsEnemyPickRune(id) then
					bot._passWhy = "enemy-closer"
				else
					local closer, closerDist = nil, mine
					for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
						if ally ~= bot and ally:IsAlive() and not ally:IsIllusion() then
							local allyDist = GetUnitToLocationDistance(ally, loc)
							if allyDist < closerDist then
								closer, closerDist = ally, allyDist
							end
						end
					end
					-- A closer bot that doesn't go for it within 1s gives it up (RuneRules.PassingYield).
					bot._passWait = bot._passWait or {}
					local wait = bot._passWait[id]
					if closer == nil or wait == nil or wait.ally ~= closer then
						wait = closer ~= nil and { ally = closer, since = DotaTime(), startDist = closerDist } or nil
						bot._passWait[id] = wait
					end
					local waited = wait ~= nil and DotaTime() - wait.since or 0
					local yield = RuneRules.PassingYield(
						closer ~= nil,
						closer ~= nil and not closer:IsBot(),
						closer ~= nil and closer:GetActiveMode() == BOT_MODE_RUNE,
						waited,
						closer ~= nil and wait ~= nil and RuneRules.AllyApproaching(wait.startDist, closerDist)
					)
					local claimKey = GetTeam() .. ":" .. id
					local claim = RuneRules.passClaims[claimKey]
					local skipWhy = nil
					local handOver = "-"
					if RuneRules.ClaimedByOther(claim, bot, DotaTime()) and claim.holder:IsAlive() then
						local holderDist = GetUnitToLocationDistance(claim.holder, loc)
						local holderName = (string.gsub(claim.holder:GetUnitName(), "npc_dota_hero_", ""))
						if RuneRules.ClaimTakeover(mine, holderDist) then
							-- Game 091, 32:37: the claim passes to the bot that is now much closer.
							RuneRules.passClaims[claimKey] =
								RuneRules.NextClaim(nil, bot, DotaTime(), bot:GetActiveMode() == BOT_MODE_RUNE)
							claim = RuneRules.passClaims[claimKey]
							local takeKey = id .. ":" .. math.floor(DotaTime() / RuneCycle(id))
							if bot._passClaimTakeKey ~= takeKey then
								bot._passClaimTakeKey = takeKey
								pcall(
									print,
									string.format(
										"[SHy-RUNE] t=%.0f %s passing-take spot=%d dist=%d over=%s holderDist=%d why=closer-than-claim",
										DotaTime(),
										(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
										id,
										mine,
										holderName,
										holderDist
									)
								)
							end
						else
							skipWhy = "claimed:" .. holderName
						end
					elseif
						closer ~= nil
						and not yield
						and bot:GetActiveMode() == BOT_MODE_ROSHAN
						and not RuneRules.TakeDuringRoshan(mine, RuneMode.PowerForRoshan(id))
					then
						-- A takeover loses to a running Roshan call (game 069 40:18-40:22: 0.97 never won over the
						-- Roshan mode), unless the power rune is about a second away. The claim passes to the
						-- nearest ally: game 092, Furion kept it at 828 and Shadow Fiend left it as claimed:furion.
						-- Only to an ally that will take it (RuneRules.RoshanClaimHandOver): a closer ally in the
						-- call beyond ROSHAN_NEAR never does, and a claim renewed for him every 3s kept a third bot
						-- off the rune (cursor review of #190).
						skipWhy = "roshan"
						local closerInRune = closer:GetActiveMode() == BOT_MODE_RUNE
						if RuneRules.RoshanClaimHandOver(closerDist, closerInRune, RuneMode.PowerForRoshan(id)) then
							handOver = "yes"
							RuneRules.passClaims[claimKey] =
								RuneRules.NextClaim(RuneRules.passClaims[claimKey], closer, DotaTime(), closerInRune)
						else
							handOver = "no"
						end
					end
					if skipWhy ~= nil and not yield then
						local skipKey = id .. ":" .. skipWhy .. ":" .. math.floor(DotaTime() / RuneCycle(id))
						if bot._passSkipKey ~= skipKey then
							bot._passSkipKey = skipKey
							pcall(
								print,
								string.format(
									"[SHy-RUNE] t=%.0f %s passing-take-skip spot=%d type=%s dist=%d why=%s closer=%s mode=%s handover=%s",
									DotaTime(),
									(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
									id,
									tostring(GetRuneType(id)),
									mine,
									skipWhy,
									closer ~= nil and (string.gsub(closer:GetUnitName(), "npc_dota_hero_", "")) or "-",
									ModeTag(bot:GetActiveMode()),
									handOver
								)
							)
						end
					end
					if yield then
						bot._passWhy = "ally:" .. (string.gsub(closer:GetUnitName(), "npc_dota_hero_", ""))
					elseif skipWhy ~= nil then
						bot._passWhy = skipWhy
					else
						local runeInfo = bot.rune.normal
						runeInfo.location = id
						runeInfo.distance = mine
						runeInfo.status = RUNE_STATUS_AVAILABLE
						runeInfo.type = GetRuneType(id)
						-- No enemy hero near: above a walking push or defend (0.95). Game 048 18:10: Night
						-- Stalker walked past the top jungle bounty 885 away on a push (passing gave 0.75).
						local passDesire = mine <= 600 and BOT_MODE_DESIRE_VERYHIGH or BOT_MODE_DESIRE_HIGH
						local enemyNear = #(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) > 0
						-- A power rune a short step away beats a chase too (maintainer, game 038: above every mode
						-- but a real retreat), unless heroes are hitting the bot. Game 066, 78:01: an invisibility
						-- rune 357 from Elder Titan, who kept chasing Omniknight (attack 0.65-0.95). Not a type -1 spot (the
						-- leftover hold in Think handles those).
						local powerStep = IsRiverRune(id)
							and runeInfo.type ~= -1
							and runeInfo.type ~= RUNE_INVALID
							and mine <= RuneRules.PASS_POWER_STEP
							and not bot:WasRecentlyDamagedByAnyHero(1.5)
						if not enemyNear or powerStep then
							passDesire = math.max(passDesire, RuneRules.PASS_DESIRE)
						end
						-- The Roshan skip above did not fire because the power rune is within ROSHAN_NEAR.
						-- 0.97 still loses to the call, so the take uses ROSHAN_NEAR_DESIRE.
						local nearDesire, nearLatch = RuneRules.RoshanNearTake(
							bot:GetActiveMode() == BOT_MODE_ROSHAN,
							RuneRules.TakeDuringRoshan(mine, RuneMode.PowerForRoshan(id)),
							bot._roshNearTake,
							id,
							DotaTime()
						)
						if nearDesire ~= nil then
							passDesire = math.max(passDesire, nearDesire)
							bot._roshNearTake = nearLatch
							RuneMode.LogRoshanNearTake(id, mine)
						end
						-- Taking it over from a closer ally: the picker rules (IsTheClosestAlly, so PickerSpot and
						-- BackUpPicker in Think) treat this bot as the picker for a few seconds, or it would hold the
						-- backup spot 450 off the rune.
						if closer ~= nil then
							bot._passTake = { id = id, untilAt = DotaTime() + RuneRules.PASS_TAKE_FOR }
							-- The team's claim: the other bots leave this rune to this one (see RuneRules.NextClaim).
							RuneRules.passClaims[claimKey] =
								RuneRules.NextClaim(claim, bot, DotaTime(), bot:GetActiveMode() == BOT_MODE_RUNE)
						end
						-- One line per rune and spawn cycle when the old rule would not have taken it.
						local logKey = id .. ":" .. math.floor(DotaTime() / RuneCycle(id))
						if (closer ~= nil or powerStep and enemyNear) and bot._passLogKey ~= logKey then
							bot._passLogKey = logKey
							pcall(
								print,
								string.format(
									"[SHy-RUNE] t=%.0f %s passing-take spot=%d type=%s dist=%d over=%s waited=%.1f des=%.2f mode=%s",
									DotaTime(),
									(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
									id,
									tostring(runeInfo.type),
									mine,
									closer ~= nil and (string.gsub(closer:GetUnitName(), "npc_dota_hero_", "")) or "-",
									waited,
									passDesire,
									ModeTag(bot:GetActiveMode())
								)
							)
						end
						bot._passHold = RuneRules.GrantTake(bot._passHold, id, passDesire, DotaTime())
						return give(passDesire, IsRiverRune(id) and "power-passing" or "bounty-passing")
					end
				end
			end
		end
	end
	-- These three come after the underfoot grab, the sweep and the passing-by grab (game 020, 79:14: Shadow Demon took
	-- the Radiant jungle bounty while his team pushed, and "team-push" stopped the sweep for the
	-- older rune beside it). The sweep only runs within 900 of a spot just taken, for ~2.4s.
	if Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot) then
		return give(BOT_MODE_DESIRE_NONE, "team-push")
	end
	local enemiesAtAncient = Fu.Utils.CountEnemyHeroesNear(GetAncient(GetTeam()):GetLocation(), 3200)
	if enemiesAtAncient >= 1 then
		return give(BOT_MODE_DESIRE_NONE, "ancient")
	end
	if Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 2 then
		return give(BOT_MODE_DESIRE_NONE, "highground")
	end
	if not Fu.IsInLaningPhase() then
		if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
			return give(BOT_MODE_DESIRE_NONE, "pushing")
		end
		local currentMode = bot:GetActiveMode()
		if
			currentMode == BOT_MODE_PUSH_TOWER_TOP
			or currentMode == BOT_MODE_PUSH_TOWER_MID
			or currentMode == BOT_MODE_PUSH_TOWER_BOT
		then
			return give(BOT_MODE_DESIRE_NONE, "push-mode")
		end
	end
	if DotaTime() >= 60 and DotaTime() < 7 * 60 then
		local laningRuneRange = 2500
		if
			activeMode == BOT_MODE_RUNE
			and bot.rune
			and bot.rune.normal
			and bot.rune.normal.location ~= nil
			and bot.rune.normal.location ~= -1
			and GetUnitToLocationDistance(bot, GetRuneSpawnLocation(bot.rune.normal.location)) < laningRuneRange
		then
			local runeStatus = GetRuneStatus(bot.rune.normal.location)
			local here = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(bot.rune.normal.location))
			-- 2:00 and 4:00 river runes are the mid's. A sidelaner who camped the
			-- 0:00 gold stays through the water spawn and picks up both.
			if runeStatus == RUNE_STATUS_AVAILABLE or runeStatus == RUNE_STATUS_UNKNOWN then
				-- A skipped rune too: game 021, 1:28-2:26, Medusa stayed by the top river spot on
				-- "laning-close" with the horn gold there given up as unpickable (skipped).
				if
					RuneMode.SidelaneSkipsRiver(bot.rune.normal.location, here)
					or RuneMode.SkipSecondLaningRune(bot.rune.normal.location)
					or RuneMode.RuneSkipped(bot.rune.normal.location)
				then
					-- fall through and let lane desire win
				elseif runeStatus == RUNE_STATUS_AVAILABLE and here <= 800 then
					return give(BOT_MODE_DESIRE_ABSOLUTE, "laning-close")
				else
					return give(BOT_MODE_DESIRE_VERYHIGH, "laning-hold")
				end
			end
		end
		local laningDesire = RuneMode.GetLaningRuneDesire(laningRuneRange)
		if laningDesire > 0 then
			return give(laningDesire, "laning")
		end
	end
	if bot.rune and bot.rune.normal then
		local searchRange = Fu.IsInLaningPhase() and 1600 or 1200
		local runeInfo = bot.rune.normal
		runeInfo.location, runeInfo.distance = RuneMode.GetBestRune()
		if runeInfo.distance > 4000 and DotaTime() >= 60 * 2 then
			return give(BOT_MODE_DESIRE_NONE, "too-far")
		end
		if DotaTime() < 0 and not bot:WasRecentlyDamagedByAnyHero(10.0) then
			return give(BOT_MODE_DESIRE_MODERATE, "pre-horn")
		end
		if not Fu.IsInLaningPhase() and runeInfo.distance > 2000 then
			return give(BOT_MODE_DESIRE_NONE, "post-lane-far")
		end
		if runeInfo.location ~= -1 then
			runeInfo.type = GetRuneType(runeInfo.location)
			runeInfo.status = GetRuneStatus(runeInfo.location)
			local runeLocation = GetRuneSpawnLocation(runeInfo.location)
			if runeInfo.distance < 1200 then
				for _, allyHero in pairs(nearbyAllies) do
					if
						allyHero ~= nil
						and not allyHero:IsBot()
						and GetUnitToLocationDistance(allyHero, runeLocation) < 2000
					then
						return give(BOT_MODE_DESIRE_NONE, "human-near")
					end
				end
			end
			if runeInfo.location == RUNE_BOUNTY_1 or runeInfo.location == RUNE_BOUNTY_2 then
				if
					runeInfo.status == RUNE_STATUS_AVAILABLE
					and (
						RuneMode.IsTeamMustSaveRune(runeInfo.location)
						or not Fu.IsInLaningPhase()
						or GetUnitToLocationDistance(bot, runeLocation) <= 500
					)
				then
					if RuneMode.IsEnemyPickRune(runeInfo.location) then
						return give(BOT_MODE_DESIRE_NONE, "enemy-closer")
					end
					local desire
					if hasBottle or botPosition >= 4 and not RuneMode.IsThereAllyWithBottle(runeLocation, 1600) then
						desire = RuneMode.GetScaledDesire(BOT_MODE_DESIRE_VERYHIGH, runeInfo.distance, 3500)
					else
						desire = RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, 3500)
					end
					return give(RuneMode.ApplyEarlyLaneRuneGate(desire, runeInfo.distance, runeInfo.status, "bounty"))
				elseif
					runeInfo.status == RUNE_STATUS_UNKNOWN
					and runeInfo.distance <= searchRange * 1.5
					and DotaTime() > 3 * 60 + 50
					and (currentMinute % 4 == 0 or currentMinute % 4 == 3 and currentSecond > 45)
				then
					return give(
						RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange),
						"bounty-unknown"
					)
				elseif
					runeInfo.status == RUNE_STATUS_MISSING
					and runeInfo.distance <= searchRange * 1.5
					and DotaTime() > 3 * 60 + 50
					and (currentMinute % 4 == 3 or currentSecond > 52)
				then
					return give(
						RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange * 2.5),
						"bounty-missing"
					)
				end
			else
				if runeInfo.status == RUNE_STATUS_AVAILABLE then
					if RuneMode.IsEnemyPickRune(runeInfo.location) then
						return give(BOT_MODE_DESIRE_NONE, "enemy-closer")
					end
					local runeType = runeInfo.type
					local desire
					if runeType == RUNE_WATER and (hasBottle or hpRatio < 0.6 or mpRatio < 0.5) then
						desire = RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, 3200)
					elseif runeType == RUNE_WATER and not hasBottle then
						desire = RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange)
					else
						local isMidLaning = assignedLane == LANE_MID and Fu.IsInLaningPhase()
						if hasBottle or not Fu.IsEarlyGame() and botPosition <= 3 then
							local baseDesire = isMidLaning and BOT_MODE_DESIRE_VERYHIGH or BOT_MODE_DESIRE_HIGH
							desire = RuneMode.GetScaledDesire(baseDesire, runeInfo.distance, searchRange * 2.5)
						else
							desire =
								RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange * 2.5)
						end
					end
					-- Starting river gold/bounty sits on power-rune spots — gate early lane oscillation.
					return give(RuneMode.ApplyEarlyLaneRuneGate(desire, runeInfo.distance, runeInfo.status, "power"))
				elseif runeInfo.status == RUNE_STATUS_UNKNOWN and DotaTime() > 113 then
					if hasBottle or not Fu.IsEarlyGame() and botPosition <= 3 then
						return give(
							RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange * 2.5),
							"power-unknown"
						)
					else
						return give(
							RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange),
							"power-unknown"
						)
					end
				elseif
					runeInfo.status == RUNE_STATUS_MISSING
					and DotaTime() > 60
					and (currentMinute % 2 == 1 and currentSecond > 53)
				then
					return give(
						RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange),
						"power-missing"
					)
				elseif
					runeInfo.status == RUNE_STATUS_UNKNOWN
					and RuneMode.IsTeamMustSaveRune(runeInfo.location)
					and DotaTime() > 113
					and runeInfo.distance <= searchRange * 2
				then
					return give(
						RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, runeInfo.distance, searchRange * 2),
						"power-save"
					)
				end
			end
			return give(BOT_MODE_DESIRE_NONE, "status-" .. StatusTag(runeInfo.status))
		end
		return give(BOT_MODE_DESIRE_NONE, "no-best")
	end
	return give(BOT_MODE_DESIRE_NONE, "no-rune")
end
local bottle = nil
function OnStart()
	local bottleSlot = bot:FindItemSlot("item_bottle")
	if bot:GetItemSlotType(bottleSlot) == ITEM_SLOT_TYPE_MAIN then
		bottle = bot:GetItemInSlot(bottleSlot)
	end
end
function OnEnd()
	bottle = nil
end
local nextPreHoldMoveTime = -math.huge
function Think()
	bot._runeDo = "fall"
	if bot._riverPickup ~= nil then
		pcall(RuneMode.RiverPickupSample)
	end
	-- A release stepping back onto its river spot (RuneMode.RiverReleaseDesire).
	local release = bot._riverRelease
	if release ~= nil and release.step then
		bot:Action_MoveToLocation(release.loc)
		doing("river-step")
		return
	end
	if bot._laneReturn ~= nil and bot._waterWalk == nil then
		bot:Action_MoveToLocation(bot._laneReturn.loc)
		doing("lane-return")
		return
	end
	if bot._waterWalk ~= nil then
		if GetUnitToLocationDistance(bot, bot._waterWalk.loc) > 200 then
			bot:Action_MoveToLocation(bot._waterWalk.loc)
			doing("water-walk")
			return
		end
		-- On the spot: stand still, for Valve's item mode to take over and pick the rune up. Once per spawn, try
		-- the pick-up order too (RuneMode.RiverPickupTry: does 7.42 allow it?).
		if DotaTime() >= bot._waterWalk.t0 then
			pcall(RuneMode.RiverPickupTry, bot._waterWalk.id, bot._waterWalk.t0)
		end
		doing("water-hold")
		return
	end
	-- A spot check walk (RuneMode.SpotCheckDesire); one GetDesire did not see for a while is dropped.
	if
		bot._spotCheck ~= nil
		and DotaTime() - bot._spotCheck.t0 > RuneRules.SPOT_CHECK_FOR + RuneRules.SPOT_CHECK_HOLD + 1
	then
		bot._spotCheck = nil
	end
	if bot._spotCheck ~= nil then
		if GetUnitToLocationDistance(bot, bot._spotCheck.loc) > 60 then
			bot:Action_MoveToLocation(bot._spotCheck.loc)
			doing("spot-check")
		else
			doing("spot-check-hold")
		end
		return
	end
	if bot._riverReturn ~= nil then
		if GetUnitToLocationDistance(bot, bot._riverReturn.loc) > RIVER_SPOT_RADIUS then
			bot:Action_MoveToLocation(bot._riverReturn.loc)
			doing("river-return-walk")
			return
		end
		pcall(RuneMode.RiverPickupTry, bot._riverReturn.id, bot._riverReturn.spawn)
		doing("river-return-hold")
		return
	end
	-- A leftover-rune hold (RuneMode.LeftoverStart gave the one pick-up order): wait for it, walk onto the spot,
	-- then stand there with no orders for Valve's item mode.
	local leftover = bot._leftover
	if leftover ~= nil then
		if leftover.phase == "try" then
			doing("leftover-try")
			return
		end
		if GetUnitToLocationDistance(bot, leftover.loc) > RuneRules.ON_SPOT then
			leftover.stopped = nil
			bot:Action_MoveToLocation(leftover.loc)
			doing("leftover-walk")
			return
		end
		if not leftover.stopped then
			leftover.stopped = true
			bot:Action_ClearActions(true)
		end
		doing("leftover-hold")
		return
	end
	if bot._goldCycle ~= nil then
		local okG, held = pcall(RuneMode.GoldCycleStep)
		if okG and held then
			return
		end
	end
	if bot:IsInvulnerable() and bot:DistanceFromFountain() < 500 then
		bot:Action_MoveToLocation(bot:GetLocation() + RandomVector(500))
		doing("fountain")
		return
	end
	if Fu.CanNotUseAction(bot) then
		doing("cant-act")
		return
	end
	-- Opening buys go to the stash once the hero has left the shop. Stay until they
	-- are in the bag, and walk back if something was stashed anyway.
	if DotaTime() < 20 and bot:GetStashValue() > 0 and bot:DistanceFromFountain() > 500 then
		bot:Action_MoveToLocation(Fu.GetTeamFountain())
		doing("stash-back")
		return
	end
	if DotaTime() < -70 and bot._openingShopDone ~= true and bot:DistanceFromFountain() < 2200 then
		if bot:DistanceFromFountain() > 350 then
			bot:Action_MoveToLocation(Fu.GetTeamFountain())
		end
		doing("pre-shop")
		return
	end
	if RuneMode.ThinkBountySweep() then
		return
	end
	-- A pick-up order in progress is left to finish for up to 3s while the bot is within 600 of
	-- the spawn spot. The rune is not always on the spawn point (game 016: water rune and gold on
	-- the bottom power spot); the engine walks to it, the bot passed 130 from the spawn point, the
	-- move-on below cancelled the pick-up, and Medusa, Doom and Invoker went back and forth. It
	-- was protected for 0.6s only. A pick-up that never lands is still reissued after that.
	if bot:GetCurrentActionType() == BOT_ACTION_TYPE_PICK_UP_RUNE then
		local target = bot.rune and bot.rune.normal and bot.rune.normal.location
		local near = target ~= nil and GetUnitToLocationDistance(bot, GetRuneSpawnLocation(target)) < 600
		if bot._runePickupAt ~= nil and DotaTime() - bot._runePickupAt < (near and 3 or 0.6) then
			doing("pickup-wait")
			return
		end
	end
	-- Lotus / wisdom shrine fallback (same gather logic as dedicated modes).
	if bot._mapObjKind ~= nil and bot._mapObjLoc ~= nil then
		local MapObj = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
		MapObj.ThinkObjective(bot, bot._mapObjLoc, bot._mapObjKind)
		doing("mapobj-" .. tostring(bot._mapObjKind))
		return
	end
	if DotaTime() < 0 then
		if Fu.IsModeTurbo() and DotaTime() < -50 then
			doing("pre-wait")
			return
		end
		local enemiesNearby = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE)
		local alliesNearby = bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE)
		if #enemiesNearby > #alliesNearby and #enemiesNearby >= 2 then
			local laneFrontLocation = GetLaneFrontLocation(GetTeam(), assignedLane or bot:GetAssignedLane(), -1500)
			bot:Action_MoveToLocation(laneFrontLocation)
			doing("pre-flee")
			return
		end
		if DotaTime() < -10 then
			local goOutLocation = RuneMode.GetGoOutLocation()
			if GetUnitToLocationDistance(bot, goOutLocation) > 300 then
				bot:Action_MoveToLocation(goOutLocation)
				doing("pre-out")
				return
			else
				if DotaTime() >= nextPreHoldMoveTime then
					bot:Action_MoveToLocation(goOutLocation + RandomVector(150))
					nextPreHoldMoveTime = DotaTime() + RandomFloat(1, 3)
					doing("pre-hold")
					return
				end
			end
			doing("pre-hold")
			return
		end
		if GetTeam() == TEAM_RADIANT then
			if assignedLane == LANE_BOT then
				bot:Action_MoveToLocation(RuneMode.PickerSpot(RUNE_BOUNTY_2))
				doing("pre-bounty2")
				return
			else
				bot:Action_MoveToLocation(RuneMode.PickerSpot(RUNE_POWERUP_1))
				doing("pre-power1")
				return
			end
		else
			if assignedLane == LANE_TOP then
				bot:Action_MoveToLocation(RuneMode.PickerSpot(RUNE_BOUNTY_1))
				doing("pre-bounty1")
				return
			else
				bot:Action_MoveToLocation(RuneMode.PickerSpot(RUNE_POWERUP_2))
				doing("pre-power2")
				return
			end
		end
	end
	if bot.rune and bot.rune.normal then
		local searchRadius = math.min(bot:GetAttackRange() + 150, 1200)
		local enemiesInRange = Fu.GetEnemiesNearLoc(bot:GetLocation(), searchRadius)
		local enemyCreeps = bot:GetNearbyCreeps(searchRadius, true)
		local runeInfo = bot.rune.normal
		local runeLocation = GetRuneSpawnLocation(runeInfo.location)
		local liveDist = GetUnitToLocationDistance(bot, runeLocation)
		local isPowerRuneSpot = runeInfo.location == RUNE_POWERUP_1 or runeInfo.location == RUNE_POWERUP_2
		-- During the mid's power check (RuneMode.PowerCheckDesire) onto the spot too, seen or not: the record needs a
		-- check within 150, and from 280 off the read can't be trusted (game 213).
		local powerCheckHere = bot._powerCheck ~= nil and bot._powerCheck.id == runeInfo.location
		if
			isPowerRuneSpot
			and DotaTime() >= 60
			and runeInfo.status ~= RUNE_STATUS_AVAILABLE
			and (DotaTime() < 7 * 60 and not IsLocationVisible(runeLocation) or powerCheckHere)
		then
			if GetUnitToLocationDistance(bot, runeLocation) > 50 then
				bot:Action_MoveToLocation(runeLocation)
				doing("move-unseen")
				return
			end
		end
		-- Don't chase heroes into enemy tower after gold/power rune bait.
		local function CanHarassNearRune(enemy)
			if not Fu.IsValidHero(enemy) or hpRatio <= 0.35 then
				return false
			end
			local towers = bot:GetNearbyTowers(1000, true)
			if Fu.IsValidBuilding(towers[1]) then
				local towerRange = (towers[1]:GetAttackRange() or 700) + 200
				if GetUnitToUnitDistance(bot, towers[1]) < towerRange then
					return false
				end
				if GetUnitToUnitDistance(enemy, towers[1]) < towerRange + 100 then
					-- Only finish if we can kill them before tower melts us.
					if not Fu.CanKillTarget(enemy, bot:GetAttackDamage() * 2.0, DAMAGE_TYPE_PHYSICAL) then
						return false
					end
				end
			end
			-- Live game 187 (#325): no hero hit that turns the enemy creeps around the bot onto it.
			local AggroRules = require(GetScriptDirectory() .. "/lib/systems/hero_hit_aggro_rules")
			local enemyNear = #(bot:GetNearbyLaneCreeps(AggroRules.RADIUS, true) or {})
			if enemyNear >= AggroRules.MIN_CREEPS then
				local ourNear = #(bot:GetNearbyLaneCreeps(AggroRules.RADIUS, false) or {})
				local hit = enemy:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
				if AggroRules.HitDrawsAggro(enemyNear, ourNear, enemy:GetHealth(), hit) then
					if DotaTime() >= (bot._heroHitAggroLogAt or -999) then
						bot._heroHitAggroLogAt = DotaTime() + 3
						print(
							string.format(
								"[SHy-LANE] t=%.0f %s hero-hit-skip why=creep-aggro src=rune target=%s creeps=%d ours=%d hp=%.2f",
								DotaTime(),
								(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
								(string.gsub(enemy:GetUnitName(), "npc_dota_hero_", "")),
								enemyNear,
								ourNear,
								hpRatio
							)
						)
					end
					return false
				end
			end
			local myDmg = bot:GetEstimatedDamageToTarget(false, enemy, 5.0, DAMAGE_TYPE_ALL)
			local theirDmg = enemy:GetEstimatedDamageToTarget(true, bot, 5.0, DAMAGE_TYPE_ALL)
			return 1.5 * myDmg > theirDmg
		end
		if runeInfo.status == RUNE_STATUS_AVAILABLE then
			if RuneMode.BackUpPicker(runeInfo.location) then
				return
			end
			-- Skipped: leave it now, from any distance (game 016: Medusa went back to a skipped spot every 3s, the
			-- target rune was kept after the skip). This check used to come after the walk-on below, so it only ran
			-- within 130: game 077, 2:15-2:29, Io looped `skipped` (walk to the lane) / `move-on` (walk back) every
			-- 0.2s about 130 from the bottom river rune for 14s (`[SHy-STUCK] t=146 wisp mode=rune/0.77`).
			if RuneMode.RuneSkipped(runeInfo.location) then
				local laneBackNow = GetLaneFrontLocation(GetTeam(), assignedLane or bot:GetAssignedLane(), -600)
				bot:Action_MoveToLocation(laneBackNow)
				doing("skipped")
				return
			end
			-- Pickup from the bank does not collect a river rune. Walk onto the point.
			-- If that walk makes no progress, leave so the lane is not abandoned.
			if liveDist > 130 then
				if liveDist <= 900 and RuneMode.RuneReachFailed(runeInfo.location, liveDist) then
					RuneMode.SkipRune(runeInfo.location, 25)
					local lane = assignedLane or bot:GetAssignedLane()
					bot:Action_MoveToLocation(GetLaneFrontLocation(GetTeam(), lane, -600))
					doing("give-up")
					return
				end
				if bottle and Fu.CanCastAbility(bottle) and liveDist < 1200 then
					local bottleCharges = bottle:GetCurrentCharges()
					if bottleCharges > 0 and (hpRatio ~= 1 or mpRatio ~= 1) then
						bot:Action_UseAbility(bottle)
						doing("bottle")
						return
					end
				end
				if liveDist > 900 then
					for _, enemyHero in pairs(enemiesInRange) do
						if CanHarassNearRune(enemyHero) then
							bot:Action_AttackUnit(enemyHero, true)
							doing("harass")
							return
						end
					end
					if
						Fu.IsValid(enemyCreeps[1])
						and Fu.CanBeAttacked(enemyCreeps[1])
						and Fu.CanKillTarget(enemyCreeps[1], bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
					then
						bot:Action_AttackUnit(enemyCreeps[1], true)
						doing("lasthit")
						return
					end
				end
				-- A river spot this walk is for (RuneMode.SpotCheckDesire: a missing read on the way is checked on the spot).
				if IsRiverRune(runeInfo.location) then
					bot._riverTarget = { id = runeInfo.location, at = DotaTime() }
				end
				bot:Action_MoveToLocation(runeLocation)
				doing("move-on")
				return
			end
			bot._runeReach = nil
			local now0 = DotaTime()
			local laneBack = GetLaneFrontLocation(GetTeam(), assignedLane or bot:GetAssignedLane(), -600)
			-- The status says up but nothing is there (GetRuneType -1, game 016 at the horn on both
			-- power spots): skip it at once.
			local rType = GetRuneType and GetRuneType(runeInfo.location) or nil
			-- Just spawned (first 10s of its cycle, the horn included): keep ordering the pick-up as
			-- before. Game 017 at 0:00: the rune read as not there yet, the empty-spot check
			-- started the sweep at 0.3s, the rune then counted as missing and the bot left; only
			-- one horn gold was taken.
			local freshSpawn = now0 < 10 or now0 % RuneCycle(runeInfo.location) < 10
			if freshSpawn then
				if IsRiverRune(runeInfo.location) and liveDist < 100 and now0 % RuneCycle(runeInfo.location) >= 3 then
					pcall(LogRuneSpot, runeInfo.location, "fresh-still-there")
				end
				bot._runePickTry = nil
				bot._runePickupAt = now0
				-- Standing right on the spawn point, the pick-up does nothing (games 015-021: Medusa
				-- and Pudge at distance 0 on the river spots, 13s of orders, no gold; game 014: the
				-- one taken was walked onto from ~390 away). After 1.5s of orders within 80 of the
				-- spot, step back 160 toward our side and order the pick-up from there, so the
				-- order walks onto the rune. One step-back per second at most.
				-- Two phases: walk 160 back (held until there, at most 1s; build 016 re-ordered the
				-- pick-up on the very next think, so the walk lasted one frame: game 022, OD and
				-- Techies moved 15 in 2s on the bottom river spot), then order the pick-up from
				-- there so the walk-in collects it. Again after 1.5s more within 80.
				local freshTry = bot._freshTry
				if freshTry == nil or freshTry.id ~= runeInfo.location or now0 - freshTry.last > 3 then
					freshTry = { id = runeInfo.location, first = now0, last = now0 }
					bot._freshTry = freshTry
				end
				freshTry.last = now0
				-- River gold lies off the reported spawn point (user pings, game 022): top (-1677, 1188)
				-- vs the API's (-1640, 1112), bottom (1137, -1124) vs (1180, -1216), the same offset
				-- of about (-40, +85) both times. The bots stood on the reported point, ~90 from it.
				-- Walk onto the gold, then order the pick-up there.
				if IsRiverRune(runeInfo.location) and rType == RUNE_BOUNTY then
					local gold = runeLocation + Vector(-40, 85, 0)
					if not freshTry.goldLogged then
						freshTry.goldLogged = true
						pcall(
							print,
							string.format(
								"[SHy-RUNE] %s t=%.1f river-gold spot=%s gold=%.0f,%.0f dist=%.0f",
								HeroTag(),
								now0,
								tostring(runeInfo.location),
								gold.x,
								gold.y,
								GetUnitToLocationDistance(bot, gold)
							)
						)
					end
					-- A teammate is running the id test here: stay where you are and leave the gold to
					-- the tester (bots group up on the rune spots at the start; game 024, three Dire bots
					-- body-blocked each other on the bottom spot).
					if bot._goldCycle == nil then
						for i = 1, 5 do
							local member = GetTeamMember(i)
							if
								member ~= nil
								and member ~= bot
								and member._goldCycle ~= nil
								and member._goldCycle.spot == runeInfo.location
							then
								if GetUnitToLocationDistance(bot, gold) < 160 then
									bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(gold, 200))
								end
								doing("river-gold-hold")
								return
							end
						end
					end
					if GetUnitToLocationDistance(bot, gold) > 40 and now0 - freshTry.first < 4 then
						bot:Action_MoveToLocation(gold)
						doing("river-gold-walk")
						return
					end
					-- On the gold: start the id test (sticky, see RuneMode.GoldCycleStep).
					if
						GetUnitToLocationDistance(bot, gold) <= 60
						and bot._goldCycle == nil
						and not bot._goldCycleDone
					then
						-- One tester per spot: three bots on one spot block each other (game 024).
						local busy = false
						for i = 1, 5 do
							local member = GetTeamMember(i)
							if
								member ~= nil
								and member ~= bot
								and member._goldCycle ~= nil
								and member._goldCycle.spot == runeInfo.location
							then
								busy = true
							end
						end
						if not busy then
							bot._goldCycle =
								{ spot = runeInfo.location, gold = gold, k = 0, at = now0 - 1, g0 = bot:GetGold() }
						end
					end
					if bot._goldCycle ~= nil and RuneMode.GoldCycleStep() then
						return
					end
				end
				if freshTry.backTo ~= nil then
					if now0 < freshTry.backUntil and GetUnitToLocationDistance(bot, freshTry.backTo) > 40 then
						bot:Action_MoveToLocation(freshTry.backTo)
						doing("pickup-stepback")
						return
					end
					freshTry.backTo = nil
					freshTry.first = now0
				end
				if liveDist < 80 and now0 - freshTry.first >= 1.5 then
					freshTry.backTo = Fu.AdjustLocationWithOffsetTowardsFountain(runeLocation, 160)
					freshTry.backUntil = now0 + 1
					if not freshTry.logged then
						freshTry.logged = true
						pcall(
							print,
							string.format(
								"[SHy-RUNE] %s t=%.1f pickup-stepback rune=%s dist=%.0f type=%s",
								HeroTag(),
								now0,
								tostring(runeInfo.location),
								liveDist,
								tostring(rType)
							)
						)
					end
					bot:Action_MoveToLocation(freshTry.backTo)
					doing("pickup-stepback")
					return
				end
				bot:Action_PickUpRune(runeInfo.location)
				doing("pickup-fresh")
				return
			end
			-- Every rune gets the sweep (name kept): bounty gold and river runes both lie off the
			-- spawn point.
			local isBounty = true
			-- Bounty gold can lie off the spawn point: circle the spot (the bounty sweep) before
			-- giving up on it. Skipping straight away cut the sweep out (game 016, 29:20:
			-- Disruptor left the jungle gold).
			bot._bountySwept = bot._bountySwept or {}
			-- One sweep per rune per spawn cycle: a new sweep is only worth it once a new rune can
			-- have spawned (it was a flat 20s, only there to stop back-to-back sweeps).
			local cycle = RuneCycle(runeInfo.location)
			local lastSweep = bot._bountySwept[runeInfo.location]
			local canSweep = BOUNTY_SWEEP_ON
				and isBounty
				and bot._bountySweep == nil
				and (lastSweep == nil or math.floor(lastSweep / cycle) < math.floor(now0 / cycle))
			local function StartSweep(why)
				bot._bountySwept[runeInfo.location] = now0
				bot._bountySweep = {
					id = runeInfo.location,
					seen = now0,
					sweepUntil = now0 + SweepTime(runeInfo.location),
					ringStart = now0,
				}
				bot._runePickTry = nil
				pcall(
					print,
					string.format(
						"[SHy-RUNE] %s t=%.1f bounty-sweep why=%s rune=%s",
						HeroTag(),
						now0,
						why,
						tostring(runeInfo.location)
					)
				)
				doing("sweep-start")
			end
			if IsRiverRune(runeInfo.location) then
				pcall(LogRuneSpot, runeInfo.location, "pickup-branch")
			end
			if canSweep and (rType == -1 or (RUNE_INVALID ~= nil and rType == RUNE_INVALID)) then
				StartSweep("no-rune")
				return
			end
			local typeUnknown = rType == -1 or (RUNE_INVALID ~= nil and rType == RUNE_INVALID)
			if typeUnknown then
				-- Status available, no type, spot in vision: a leftover rune (RuneRules.IsLeftover). One pick-up order,
				-- then hold the spot for Valve's item mode (RuneMode.LeftoverStart); once per spot and spawn cycle. It
				-- replaces the blind pick-up loop (game 063: 14-20 orders per visit at distance 0, every one failed).
				local cycle = RuneCycle(runeInfo.location)
				local okV, visible = pcall(IsLocationVisible, runeLocation)
				bot._leftoverDone = bot._leftoverDone or {}
				if
					bot._leftoverDone[runeInfo.location] ~= math.floor(now0 / cycle)
					and RuneRules.IsLeftover(
						RawGetRuneStatus(runeInfo.location) == RUNE_STATUS_AVAILABLE,
						rType,
						RUNE_INVALID,
						okV and visible,
						now0 % cycle
					)
				then
					RuneMode.LeftoverStart(runeInfo.location, runeLocation, rType, liveDist)
					doing("leftover-try")
					return
				end
				pcall(
					print,
					string.format(
						"[SHy-RUNE] %s t=%.1f no-rune rune=%s dist=%.0f",
						HeroTag(),
						now0,
						tostring(runeInfo.location),
						liveDist
					)
				)
				bot._runePickTry = nil
				RuneMode.SkipRune(runeInfo.location, 30)
				bot:Action_MoveToLocation(laneBack)
				doing("no-rune")
				return
			end
			-- On the rune and the pick-up keeps not happening (game 015, 2:28: Medusa went back and forth on the
			-- bottom water rune, pick-up action, 64 moved in 10s): at most 3 orders, 1s apart (RuneRules.PickupStep; it
			-- counted thinks before, 19 orders in 3s), then skip it for 30s and say so.
			local now = DotaTime()
			if
				bot._runePickTry == nil
				or bot._runePickTry.id ~= runeInfo.location
				-- 8s since the last order (not the first): a pick-up in progress waits up to 3s per order (pickup-wait
				-- above), so 3 orders can take 9s and a reset from the first order would never let it fail.
				or now - (bot._runePickTry.last or bot._runePickTry.first) > 8
			then
				bot._runePickTry = { id = runeInfo.location, first = now, n = 0 }
			end
			local pickStep = RuneRules.PickupStep(bot._runePickTry, now)
			if pickStep == "wait" then
				doing("pickup-wait")
				return
			end
			if pickStep == "fail" and canSweep then
				StartSweep("pickup-failed")
				return
			end
			if pickStep == "fail" then
				pcall(
					print,
					string.format(
						"[SHy-RUNE] %s t=%.1f pickup-failed rune=%s tries=%d dist=%.0f type=%s",
						HeroTag(),
						now,
						tostring(runeInfo.location),
						bot._runePickTry.n,
						liveDist,
						tostring(GetRuneType and GetRuneType(runeInfo.location) or "?")
					)
				)
				bot._runePickTry = nil
				-- River gold (a bounty on a power spot) that will not pick up stays that way: skip
				-- it until the next power rune spawn (every 2 min), not just 30s, so the water or
				-- power rune that spawns there is still taken.
				local skipFor = 30
				if IsRiverRune(runeInfo.location) and GetRuneType and GetRuneType(runeInfo.location) == RUNE_BOUNTY then
					skipFor = math.max(30, 120 - (now % 120) + 1)
				end
				RuneMode.SkipRune(runeInfo.location, skipFor)
				local failedType = GetRuneType and GetRuneType(runeInfo.location)
				if
					IsRiverRune(runeInfo.location)
					and (failedType == -1 or (RUNE_INVALID ~= nil and failedType == RUNE_INVALID))
				then
					bot._staleCycle = bot._staleCycle or {}
					bot._staleCycle[runeInfo.location] = math.floor(now / RuneCycle(runeInfo.location))
					pcall(
						print,
						string.format(
							"[SHy-RUNE] %s t=%.1f stale-status rune=%s (available, type -1, nothing to pick up)",
							HeroTag(),
							now,
							tostring(runeInfo.location)
						)
					)
				end
				bot:Action_MoveToLocation(GetLaneFrontLocation(GetTeam(), assignedLane or bot:GetAssignedLane(), -600))
				doing("pickup-failed")
				return
			end
			bot._runePickTry.n = bot._runePickTry.n + 1
			bot._runePickTry.last = now
			bot._runePickupAt = now
			RuneMode.NoteBountyGrab(runeInfo.location)
			RuneMode.NoteLaneRuneTake(runeInfo.location)
			-- A real rune (game 016: water rune) and the pick-up from ~110 away kept failing: from the second order on,
			-- step onto the spawn spot first, then pick up.
			if liveDist > 60 and bot._runePickTry.n >= 2 then
				bot:Action_MoveToLocation(runeLocation)
				bot:ActionQueue_PickUpRune(runeInfo.location)
				doing("step-pickup")
				return
			end
			bot:Action_PickUpRune(runeInfo.location)
			if bot._pickupResult == nil then
				bot._pickupResult = { id = runeInfo.location, at = DotaTime() }
			end
			doing("pickup")
			return
		else
			if liveDist > 500 then
				for _, enemyHero in pairs(enemiesInRange) do
					if CanHarassNearRune(enemyHero) then
						bot:Action_AttackUnit(enemyHero, true)
						doing("harass")
						return
					end
				end
				if
					Fu.IsValid(enemyCreeps[1])
					and Fu.CanBeAttacked(enemyCreeps[1])
					and Fu.CanKillTarget(enemyCreeps[1], bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
				then
					bot:Action_AttackUnit(enemyCreeps[1], true)
					doing("lasthit")
					return
				end
			end
			local step = math.max(0, liveDist - 280)
			local stand = Fu.Site.GetXUnitsTowardsLocation(bot, runeLocation, step) or runeLocation
			bot.rune.location = stand
			bot:Action_MoveToLocation(stand)
			doing("move-down")
			return
		end
	end
	doing("no-target")
end
function RuneMode.InitRune()
	if bot.rune == nil then
		bot.rune = {
			normal = { time = 0, type = nil, location = nil, distance = 0, status = RUNE_STATUS_MISSING },
			location = nil,
		}
	end
end
-- Bounty runes never despawn. A new one spawns beside the old one, but the bot API
-- still has a single id for that jungle spot. PickUpRune takes the one on the point
-- and then reports the spot missing, so the older rune is left unless we walk onto it.
local BOUNTY_SWEEP = {
	Vector(160, 0, 0),
	Vector(113, 113, 0),
	Vector(0, 160, 0),
	Vector(-113, 113, 0),
	Vector(-160, 0, 0),
	Vector(-113, -113, 0),
	Vector(0, -160, 0),
	Vector(113, -113, 0),
}
-- The circle walk around a jungle bounty spot after a pickup is off (user call): in the logged
-- games it ran 66 times and found 1 extra rune, held the bot 2.4s after every bounty, and since build
-- 045 bounties no longer stack; a leftover rune is picked up by Valve's item mode (BOUNTY_SWEEP_ON, top of file).
function RuneMode.NoteBountyGrab(runeId)
	if not BOUNTY_SWEEP_ON then
		return
	end
	local now = DotaTime()
	local sweep = bot._bountySweep
	if sweep == nil or sweep.id ~= runeId or (sweep.sweepUntil ~= nil and now > sweep.sweepUntil) then
		bot._bountySweep = { id = runeId, seen = now }
		return
	end
	if sweep.sweepUntil == nil then
		sweep.seen = now
	end
end
function RuneMode.BountySweepState()
	if not BOUNTY_SWEEP_ON then
		bot._bountySweep = nil
		return nil
	end
	local sweep = bot._bountySweep
	if sweep == nil then
		return nil
	end
	local now = DotaTime()
	if sweep.sweepUntil ~= nil and now > sweep.sweepUntil then
		bot._bountySweep = nil
		return nil
	end
	local loc = GetRuneSpawnLocation(sweep.id)
	local dist = GetUnitToLocationDistance(bot, loc)
	local status = GetRuneStatus(sweep.id)
	if sweep.sweepUntil == nil then
		-- Still walking up to the registered rune. The ring starts once that one is gone.
		if status == RUNE_STATUS_AVAILABLE then
			if now - sweep.seen > 1.5 then
				bot._bountySweep = nil
			end
			return nil
		end
		if dist > 900 then
			if now - sweep.seen > 1.5 then
				bot._bountySweep = nil
			end
			return nil
		end
		sweep.sweepUntil = now + SweepTime(sweep.id)
		sweep.ringStart = now
	end
	if dist > 900 then
		return nil
	end
	return sweep, loc, dist, status
end
function RuneMode.BountySweepDesire()
	local sweep, loc, dist, status = RuneMode.BountySweepState()
	if sweep == nil then
		return nil
	end
	local runeInfo = bot.rune.normal
	runeInfo.location = sweep.id
	runeInfo.distance = dist
	runeInfo.status = status
	runeInfo.type = RUNE_BOUNTY
	return BOT_MODE_DESIRE_ABSOLUTE
end
function RuneMode.ThinkBountySweep()
	local sweep, loc = RuneMode.BountySweepState()
	if sweep == nil then
		return false
	end
	local step = math.floor((DotaTime() - sweep.ringStart) / 0.3)
	local idx = step % #BOUNTY_SWEEP + 1
	local dest = loc + BOUNTY_SWEEP[idx]
	if GetUnitToLocationDistance(bot, dest) <= 50 then
		bot._runePickupAt = DotaTime()
		RuneMode.NoteLaneRuneTake(sweep.id)
		bot:Action_PickUpRune(sweep.id)
		doing("sweep-pick")
		return true
	end
	bot:Action_MoveToLocation(dest)
	doing("sweep")
	return true
end
function RuneMode.SkipRune(id, seconds)
	bot._runeSkip = bot._runeSkip or {}
	bot._runeSkip[id] = DotaTime() + (seconds or 25)
	bot._earlyRuneCommit = nil
	bot._runeReach = nil
end
-- Team memory (user call): the rune status the bot API gives is per team and stays at its last
-- reading when the spot is fogged, with the time since it was seen. A spot whose last reading is
-- "missing" and was seen after its latest spawn (bounty every 240s, river every 120s) has been
-- checked or picked this cycle by someone on the team: nobody goes there until it spawns again.
-- A spot last seen before its latest spawn is treated as holding a rune; "available" is trusted.
-- The team's check record comes first (RuneRules.NoteCheck, game 213): a spot an ally found empty or taken on the spot
-- in this cycle is skipped by the others (rune-check-skip). Then the API reading as before. A walk already going to a
-- river spot does not stop on that reading (RuneMode.SpotCheckDesire), and the mid's power check and the river return
-- use only the record.
function RuneMode.CheckedEmpty(id)
	local now = DotaTime()
	if now < 0 then
		return false
	end
	local cycle = RuneCycle(id)
	local lastSpawn = math.floor(now / cycle) * cycle
	local check = RuneRules.CheckThisCycle(RuneRules.runeChecks, RuneMode.CheckKey(id), lastSpawn)
	if RuneRules.CheckedEmpty(check) then
		RuneMode.LogCheckSkip(id, check, lastSpawn)
		return true
	end
	if GetRuneStatus(id) ~= RUNE_STATUS_MISSING then
		return false
	end
	local okS, seen = pcall(GetRuneTimeSinceSeen, id)
	if not okS or type(seen) ~= "number" or seen < 0 then
		return false
	end
	return now - seen >= lastSpawn + 1
end
-- River gold (a bounty on a power spot, the horn) and water runes cannot be picked up by bots: game
-- 025, Medusa stood on the gold (user pings) and tried rune ids 0-7 with Action_PickUpRune and 0-6
-- with ActionPush_PickUpRune, no gold; every game since game 015 failed the same way, water runes
-- included. They are skipped once the game starts; the pre-horn grouping at the rune spots stays.
-- Jungle bounties and river power runes are picked up normally.
local function UnpickableRiverRune(id)
	if not IsRiverRune(id) or DotaTime() < 0 then
		return false
	end
	-- The single-picker attempt (build 037) failed too (game 027): no exception any more.
	local runeType = GetRuneType and GetRuneType(id) or nil
	return runeType == RUNE_BOUNTY or (RUNE_WATER ~= nil and runeType == RUNE_WATER)
end
function RuneMode.RuneSkipped(id)
	if UnpickableRiverRune(id) then
		return true
	end
	local untilAt = bot._runeSkip and bot._runeSkip[id]
	if untilAt ~= nil and DotaTime() < untilAt then
		return true
	end
	return RuneMode.CheckedEmpty(id)
end
function RuneMode.RuneReachFailed(id, dist)
	local now = DotaTime()
	local reach = bot._runeReach
	if reach == nil or reach.id ~= id then
		bot._runeReach = { id = id, since = now, best = dist }
		return false
	end
	if dist + 30 < reach.best then
		reach.best = dist
		reach.since = now
		return false
	end
	local limit = 4
	local loc = GetRuneSpawnLocation(id)
	local mine = GetUnitToLocationDistance(bot, loc)
	for playerIndex = 1, 5 do
		local member = GetTeamMember(playerIndex)
		if
			Fu.IsValidHero(member)
			and member ~= bot
			and member:IsAlive()
			and GetUnitToLocationDistance(member, loc) + 80 < mine
		then
			limit = 2
			break
		end
	end
	return now - reach.since >= limit
end
-- The bot's lane needs it: laning phase, the bot within 1500 of its lane's creep front, an enemy
-- lane creep within 1000 of that front, and the lane not pushed (its front farther than 1600 from
-- the enemy T1 of that lane, and our creeps at the front not clearly outnumbering theirs).
-- The creeps are counted at the front, not around the bot (game 159, 2:28-2:36: the mid walked
-- toward the power rune beside the mid wave, the wave came within 1000 of him and left again, the
-- answer flipped every 1-2s and so did the rune desire, laning-hold 0.60 / lane-busy 0.00, and he
-- went back and forth for 8s). An answer is also held RuneMode.LANE_BUSY_HOLD seconds.
local LANE_T1 = { [LANE_TOP] = TOWER_TOP_1, [LANE_MID] = TOWER_MID_1, [LANE_BOT] = TOWER_BOT_1 }
RuneMode.LANE_BUSY_HOLD = 4
function RuneMode.LaneCreepsNear(list, loc, radius)
	local count = 0
	for _, creep in pairs(GetUnitList(list) or {}) do
		if
			creep ~= nil
			and creep:IsAlive()
			and string.find(creep:GetUnitName() or "", "guys", 1, true) ~= nil
			and GetUnitToLocationDistance(creep, loc) <= radius
		then
			count = count + 1
		end
	end
	return count
end
function RuneMode.LaneBusyNow()
	if not Fu.IsInLaningPhase() or not bot:IsAlive() then
		return false, "-"
	end
	local lane = assignedLane or bot:GetAssignedLane()
	local front = GetLaneFrontLocation(GetTeam(), lane, 0)
	if front == nil or GetUnitToLocationDistance(bot, front) > 1500 then
		return false, "far"
	end
	local theirs = RuneMode.LaneCreepsNear(UNIT_LIST_ENEMY_CREEPS, front, 1000)
	if theirs == 0 then
		return false, "no-wave"
	end
	-- Pushed: the front within 1600 of their T1 (game 023, 3:00: Disruptor's lane pushed, he was by the bottom lotus
	-- pool and the deferral still held) and on their side of the lane, with our creeps at least as many (game 189,
	-- t=116: the mid front at the river read "pushed" at 4/4 and Sniper left for the 2:00 rune). Winning only with at
	-- most one enemy creep left (games 159 and 166). RuneRules.WaveSafeToLeave.
	local t1 = LANE_T1[lane] and GetTower(GetOpposingTeam(), LANE_T1[lane]) or nil
	local ourT1 = LANE_T1[lane] and GetTower(GetTeam(), LANE_T1[lane]) or nil
	local ours = RuneMode.LaneCreepsNear(UNIT_LIST_ALLIED_CREEPS, front, 1000)
	local safe, why = RuneRules.WaveSafeToLeave(
		theirs,
		ours,
		t1 ~= nil and GetUnitToLocationDistance(t1, front) or nil,
		ourT1 ~= nil and GetUnitToLocationDistance(ourT1, front) or nil
	)
	if safe then
		return false, why
	end
	return true, string.format("wave:%d/%d", theirs, ours)
end
function RuneMode.LaneBusy()
	local now = DotaTime()
	local held = bot._laneBusyHeld
	if held ~= nil and now >= held.from and now < held.from + RuneMode.LANE_BUSY_HOLD then
		return held.busy
	end
	local busy, why = RuneMode.LaneBusyNow()
	-- A free read counts once it held RuneRules.FREE_CONFIRM s (game 189 t=112 -> 116: wave 4/4, then one free read
	-- as the waves met at the river): until then the lane stays busy, re-checked when the confirm time is up.
	if busy then
		bot._laneFreeSince = nil
	elseif held ~= nil and held.busy then
		bot._laneFreeSince = bot._laneFreeSince or now
		if not RuneRules.FreeConfirmed(bot._laneFreeSince, now) then
			bot._laneBusyHeld = { busy = true, from = now - RuneMode.LANE_BUSY_HOLD + RuneRules.FREE_CONFIRM }
			return true
		end
	end
	if held == nil or held.busy ~= busy then
		pcall(
			print,
			string.format(
				"[SHy-RUNE] %s t=%.0f lane-busy=%s why=%s held=%.1f",
				HeroTag(),
				now,
				tostring(busy),
				why,
				held ~= nil and now - held.from or -1
			)
		)
	end
	bot._laneBusyHeld = { busy = busy, from = now }
	return busy
end
-- Once per 10s per bot: a rune or objective was set aside for the lane.
function RuneMode.NoteLaneDefer()
	local now = DotaTime()
	if now < (bot._laneDeferLogAt or -999) then
		return
	end
	bot._laneDeferLogAt = now + 10
	pcall(print, string.format("[SHy-RUNE] %s t=%.0f lane-busy defer", HeroTag(), now))
end
RuneMode.checkKeys = {}
function RuneMode.CheckKey(id)
	local key = RuneMode.checkKeys[id]
	if key == nil then
		key = GetTeam() .. ":" .. id
		RuneMode.checkKeys[id] = key
	end
	return key
end
function RuneMode.HeroName()
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end
-- Outnumbered within 1600, or under 40% HP: no check walk.
function RuneMode.InDanger()
	return not bot:IsAlive() or #nearbyEnemies > #nearbyAllies or hpRatio < 0.4
end
-- The team's rune check record (RuneRules.NoteCheck): a bot within 150 of a spot notes what it found, every 0.25 s.
--   [SHy-RUNE] t= <hero> rune-check spot= cycle= found=up|taken|empty by=<hero>   when the record changes
function RuneMode.NoteRuneChecks()
	local now = DotaTime()
	if now < 0 or now < (bot._runeCheckAt or -999) then
		return
	end
	bot._runeCheckAt = now + 0.25
	for _, id in ipairs(runeIds) do
		if GetUnitToLocationDistance(bot, GetRuneSpawnLocation(id)) <= RuneRules.SPOT_CHECK_NEAR then
			local cycle = math.floor(now / RuneCycle(id)) * RuneCycle(id)
			local changed, found = RuneRules.NoteCheck(
				RuneRules.runeChecks,
				RuneMode.CheckKey(id),
				cycle,
				now,
				GetRuneStatus(id) == RUNE_STATUS_AVAILABLE,
				RuneMode.HeroName()
			)
			if changed then
				pcall(
					print,
					string.format(
						"[SHy-RUNE] t=%.0f %s rune-check spot=%d cycle=%d found=%s by=%s type=%s vis=%d",
						now,
						RuneMode.HeroName(),
						id,
						cycle,
						tostring(found),
						RuneMode.HeroName(),
						tostring(GetRuneType(id)),
						IsLocationVisible(GetRuneSpawnLocation(id)) and 1 or 0
					)
				)
			end
		end
	end
end
-- [SHy-RUNE] t= <hero> rune-check-skip spot= why=checked-by=<hero> found=: once per spot and cycle per bot.
function RuneMode.LogCheckSkip(id, check, cycle)
	if check.by == RuneMode.HeroName() then
		return
	end
	bot._checkSkipLogged = bot._checkSkipLogged or {}
	if bot._checkSkipLogged[id] == cycle then
		return
	end
	bot._checkSkipLogged[id] = cycle
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s rune-check-skip spot=%d why=checked-by=%s found=%s",
			DotaTime(),
			RuneMode.HeroName(),
			id,
			tostring(check.by),
			tostring(check.found)
		)
	)
end
-- A walk to a river spot (Think's move-on) whose read turns missing while no ally checked it in this cycle
-- (RuneRules.KeepWalkOnMissing, game 213 5:05: Puck turned back 844 from the top water rune on a missing read). The
-- bot goes on to within 150 at RuneRules.SPOT_CHECK_DESIRE, for up to SPOT_CHECK_FOR s, until a check of this cycle is
-- made there (its own on arrival or an ally's), the spot reads up again from afar (the pick-up rules take over), or
-- it is in danger.
--   [SHy-RUNE] t= <hero> rune-check-walk spot= dist= cycle=   /   rune-check-walk-end why= spot= dist= took=
--   (why=found-up|found-empty|found-taken|held|reads-up|enemy-closer|timeout|danger)
function RuneMode.SpotCheckDesire()
	local now = DotaTime()
	local walk = bot._spotCheck
	if walk == nil then
		local target = bot._riverTarget
		if target == nil or now - target.at > 1 or GetRuneStatus(target.id) ~= RUNE_STATUS_MISSING then
			return nil
		end
		bot._riverTarget = nil
		local loc = GetRuneSpawnLocation(target.id)
		local dist = GetUnitToLocationDistance(bot, loc)
		local cycle = math.floor(now / RuneCycle(target.id)) * RuneCycle(target.id)
		local check = RuneRules.CheckThisCycle(RuneRules.runeChecks, RuneMode.CheckKey(target.id), cycle)
		-- Not when a visible enemy hero is closer to the spot: he most likely just took it.
		if
			dist > RuneRules.SPOT_CHECK_RANGE
			or RuneMode.InDanger()
			or not RuneRules.KeepWalkOnMissing(true, true, dist, check)
			or RuneRules.EnemyCloser(dist, RuneMode.EnemyDistsTo(loc))
		then
			return nil
		end
		walk = { id = target.id, loc = loc, cycle = cycle, t0 = now }
		bot._spotCheck = walk
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s rune-check-walk spot=%d dist=%d cycle=%d",
				now,
				RuneMode.HeroName(),
				walk.id,
				dist,
				cycle
			)
		)
	end
	local dist = GetUnitToLocationDistance(bot, walk.loc)
	local check = RuneRules.CheckThisCycle(RuneRules.runeChecks, RuneMode.CheckKey(walk.id), walk.cycle)
	-- A river bounty or water rune can't be ordered picked up (UnpickableRiverRune): on finding one, stand on the spot
	-- for Valve's item mode (as the river-return hold does) until it is taken or SPOT_CHECK_HOLD s pass.
	local unpickable = UnpickableRiverRune(walk.id)
	local why = nil
	if RuneMode.InDanger() then
		why = "danger"
	elseif now - walk.t0 > RuneRules.SPOT_CHECK_FOR + (walk.holdAt ~= nil and RuneRules.SPOT_CHECK_HOLD or 0) then
		why = "timeout"
	elseif check ~= nil and check.at >= walk.t0 and not (check.found == "up" and unpickable) then
		why = "found-" .. tostring(check.found)
	elseif check ~= nil and check.at >= walk.t0 then
		walk.holdAt = walk.holdAt or now
		if now - walk.holdAt > RuneRules.SPOT_CHECK_HOLD then
			why = "held"
		end
	elseif dist > RuneRules.SPOT_CHECK_NEAR and GetRuneStatus(walk.id) == RUNE_STATUS_AVAILABLE and not unpickable then
		why = "reads-up"
	elseif RuneRules.EnemyCloser(dist, RuneMode.EnemyDistsTo(walk.loc)) then
		why = "enemy-closer"
	end
	if why == nil then
		return walk.holdAt ~= nil and RuneRules.SPOT_CHECK_HOLD_DESIRE or RuneRules.SPOT_CHECK_DESIRE
	end
	bot._spotCheck = nil
	pcall(
		print,
		string.format(
			"[SHy-RUNE] t=%.0f %s rune-check-walk-end why=%s spot=%d dist=%d took=%.1f",
			now,
			RuneMode.HeroName(),
			why,
			walk.id,
			dist,
			now - walk.t0
		)
	)
	return nil
end
-- The mid's power-rune check from the 6:00 spawn through the laning phase (RuneRules.PowerCheckSpawn and
-- PowerCheckStep, #32 game 213). Returns its desire while a check runs, nil otherwise. Think walks to the spot through
-- bot.rune.normal (standing 280 off it while it reads missing or unknown) and takes the rune once it shows.
--   [SHy-RUNE] t= <hero> power-window spot= spawn= status= dist= lane=busy|free des=   once per spawn
--   [SHy-RUNE] t= <hero> power-window-end why=danger|timeout|far|empty|taken|ally-on-it|far-wave|far-route spot= ...
--   [SHy-RUNE] t= <hero> power-window-far spot= go|skip why=late|checked|wave|route dist=   when the near spot was empty
function RuneMode.PowerCheckDesire()
	local now = DotaTime()
	local danger = RuneMode.InDanger()
	local check = bot._powerCheck
	if check == nil then
		if botPosition ~= 2 or danger or not Fu.IsInLaningPhase() then
			return nil
		end
		local spawn = RuneRules.PowerCheckSpawn(now)
		if spawn == nil or bot._powerCheckSpawn == spawn then
			return nil
		end
		local bestId, bestDist = nil, RuneRules.POWER_CHECK_RANGE
		for _, id in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
			local dist = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(id))
			if
				dist < bestDist
				and not RuneMode.IsHumanDangerPingedRune(id)
				and not RuneMode.IsAllyWithBottleCloser(id)
			then
				bestId, bestDist = id, dist
			end
		end
		if bestId == nil then
			return nil
		end
		bot._powerCheckSpawn = spawn
		check = { id = bestId, spawn = spawn, t0 = now, loc = GetRuneSpawnLocation(bestId) }
		bot._powerCheck = check
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s power-window spot=%d spawn=%d status=%s dist=%d lane=%s des=%.2f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				bestId,
				spawn,
				StatusTag(GetRuneStatus(bestId)),
				bestDist,
				RuneMode.LaneBusy() and "busy" or "free",
				RuneRules.POWER_CHECK_DESIRE
			)
		)
	end
	local dist = GetUnitToLocationDistance(bot, check.loc)
	local status = GetRuneStatus(check.id)
	local checked = now >= check.spawn
			and RuneRules.CheckThisCycle(RuneRules.runeChecks, RuneMode.CheckKey(check.id), check.spawn)
		or nil
	local step, why = RuneRules.PowerCheckStep(now - check.spawn, dist, checked, danger, RuneMode.HeroName(), check.far)
	-- On the way to the other spot: dropped as soon as our wave stops pushing or an enemy shows near the way.
	if step == "go" and check.far and now >= (check.farReadAt or -999) then
		check.farReadAt = now + 0.5
		if not RuneMode.LaneWavePushing() then
			step, why = "end", "far-wave"
		elseif not RuneMode.FarRouteSafe(check.loc) then
			step, why = "end", "far-route"
		end
	end
	-- The near spot found empty: maybe on to the other one (RuneRules.PowerFarDecision).
	if step == "end" and why == "empty" and not check.far then
		local farId = check.id == RUNE_POWERUP_1 and RUNE_POWERUP_2 or RUNE_POWERUP_1
		local farLoc = GetRuneSpawnLocation(farId)
		local farCheck = RuneRules.CheckThisCycle(RuneRules.runeChecks, RuneMode.CheckKey(farId), check.spawn)
		local inLaning = Fu.IsInLaningPhase()
		local sinceSpawn = now - check.spawn
		local pushing = inLaning and RuneMode.LaneWavePushing()
		local routeSafe = pushing and RuneMode.FarRouteSafe(farLoc)
		local go, farWhy = RuneRules.PowerFarDecision(inLaning, sinceSpawn, farCheck ~= nil, pushing, routeSafe)
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s power-window-far spot=%d %s why=%s dist=%d",
				now,
				RuneMode.HeroName(),
				farId,
				go,
				tostring(farWhy or "-"),
				GetUnitToLocationDistance(bot, farLoc)
			)
		)
		if go == "go" then
			check.id, check.loc, check.far = farId, farLoc, true
			check.farReadAt = now + 0.5
			step, why = "go", nil
		end
	end
	if step == "end" then
		bot._powerCheck = nil
		pcall(
			print,
			string.format(
				"[SHy-RUNE] t=%.0f %s power-window-end why=%s spot=%d status=%s dist=%d took=%.0f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(why),
				check.id,
				StatusTag(status),
				dist,
				now - check.t0
			)
		)
		if why ~= "danger" then
			pcall(RuneMode.StartLaneReturn, "power-" .. tostring(why))
		end
		return nil
	end
	if bot.rune and bot.rune.normal then
		bot.rune.normal.location = check.id
		bot.rune.normal.distance = dist
		bot.rune.normal.status = status
		bot.rune.normal.type = GetRuneType(check.id)
	end
	return RuneRules.POWER_CHECK_DESIRE
end
-- Our lane's wave pushes (RuneRules.WavePushing), read at the lane front wherever the bot is.
function RuneMode.LaneWavePushing()
	local lane = assignedLane or bot:GetAssignedLane()
	local front = GetLaneFrontLocation(GetTeam(), lane, 0)
	if front == nil then
		return false
	end
	local t1 = LANE_T1[lane] and GetTower(GetOpposingTeam(), LANE_T1[lane]) or nil
	local ourT1 = LANE_T1[lane] and GetTower(GetTeam(), LANE_T1[lane]) or nil
	return RuneRules.WavePushing(
		RuneMode.LaneCreepsNear(UNIT_LIST_ENEMY_CREEPS, front, 1000),
		RuneMode.LaneCreepsNear(UNIT_LIST_ALLIED_CREEPS, front, 1000),
		t1 ~= nil and GetUnitToLocationDistance(t1, front) or nil,
		ourT1 ~= nil and GetUnitToLocationDistance(ourT1, front) or nil
	)
end
-- The way from the bot to loc is safe (RuneRules.FarRouteSafe): enemy heroes seen in the last 5 s, from their last
-- seen spots.
function RuneMode.FarRouteSafe(loc)
	local enemies = {}
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local lastSeen = info ~= nil and info[1] or nil
			if lastSeen ~= nil and lastSeen.location ~= nil and lastSeen.time_since_seen < 5 then
				enemies[#enemies + 1] = { x = lastSeen.location.x, y = lastSeen.location.y }
			end
		end
	end
	local me = bot:GetLocation()
	return RuneRules.FarRouteSafe(
		{ x = me.x, y = me.y },
		{ x = loc.x, y = loc.y },
		enemies,
		#(Fu.GetEnemiesNearLoc(loc, RuneRules.POWER_FAR_ROUTE_PAD) or {}),
		#(Fu.GetAlliesNearLoc(loc, RuneRules.POWER_FAR_ROUTE_PAD) or {}) + 1
	)
end
function RuneMode.ClosestAvailableRune(maxDist)
	local best, bestDist = nil, maxDist or 700
	local now = DotaTime()
	for _, rune in pairs(runeIds) do
		-- Jungle bounties spawn every 4 minutes and report missing until the bot has vision.
		local bountyDue = (rune == RUNE_BOUNTY_1 or rune == RUNE_BOUNTY_2)
			and now >= BOUNTY_CYCLE - 10
			and now % BOUNTY_CYCLE <= 50
		if
			GetRuneStatus(rune) == RUNE_STATUS_AVAILABLE or (bountyDue and GetRuneStatus(rune) ~= RUNE_STATUS_MISSING)
		then
			if RuneMode.RuneSkipped(rune) then
				goto continue_rune
			end
			local dist = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(rune))
			if dist < bestDist then
				best = rune
				bestDist = dist
			end
		end
		::continue_rune::
	end
	return best, bestDist
end
function RuneMode.IsSuitableToPickRune()
	if RuneMode.IsNearRune(bot, 550) then
		return true
	end
	local runeLocation = GetRuneSpawnLocation(bot.rune.normal.location)
	if
		Fu.IsRetreating(bot) and activeModeDesire > BOT_MODE_DESIRE_HIGH
		or #nearbyEnemies >= 1 and #Fu.GetHeroesTargetingUnit(nearbyEnemies, bot) > 0
		or bot:WasRecentlyDamagedByAnyHero(5.0) and Fu.IsRetreating(bot)
		or GetUnitToUnitDistance(bot, GetAncient(GetTeam())) < 2500 and DotaTime() > 0
		or GetUnitToUnitDistance(bot, GetAncient(GetOpposingTeam())) < 4000
		or bot:HasModifier("modifier_item_shadow_amulet_fade")
	then
		return false
	end
	return true
end
function RuneMode.IsNearRune(unit, radius)
	radius = radius or 600
	for _, runeId in pairs(runeIds) do
		local runeLocation = GetRuneSpawnLocation(runeId)
		if GetUnitToLocationDistance(unit, runeLocation) <= radius then
			return true
		end
	end
	return false
end
function RuneMode.NoteLaneRuneTake(id)
	if DotaTime() >= 6 * 60 then
		return
	end
	bot._laneRuneTaken = { id = id, untilAt = DotaTime() + 25 }
end
function RuneMode.SkipSecondLaningRune(id)
	local taken = bot._laneRuneTaken
	if taken == nil or DotaTime() >= 6 * 60 or DotaTime() > taken.untilAt then
		return false
	end
	return id ~= taken.id
end
-- After the horn, the river spot is the mid's. 0:00 gold and 2:00 water share it,
-- and a sidelaner who stays there picks up both.
function RuneMode.SidelaneSkipsRiver(id, dist)
	if id ~= RUNE_POWERUP_1 and id ~= RUNE_POWERUP_2 then
		return false
	end
	local now = DotaTime()
	if now < 50 or now >= 6 * 60 then
		return false
	end
	if botPosition == 2 then
		return false
	end
	return (dist or 99999) > 160
end
function RuneMode.GetBestRune()
	currentMinute = math.floor(DotaTime() / 60)
	currentSecond = DotaTime() % 60
	local bestRune = -1
	local bestDistance = math.huge
	for _, runeId in pairs(runeIds) do
		local runeLocation = GetRuneSpawnLocation(runeId)
		if
			RuneMode.IsTheClosestAlly(bot, runeLocation)
			and not RuneMode.IsPingedByHumanPlayer(runeLocation, math.huge)
			and not IsHumanClaimingRune(runeId)
			and not RuneMode.RuneSkipped(runeId)
			and not RuneMode.IsMissing(runeId)
		then
			-- The horn gold on power-rune spots is for whoever stands closest. Leaving it to a
			-- nearby core stalled both, since the core is not the closest ally.
			local hornGold = DotaTime() < 70
			local dist = GetUnitToLocationDistance(bot, runeLocation)
			if RuneMode.SidelaneSkipsRiver(runeId, dist) or RuneMode.SkipSecondLaningRune(runeId) then
				-- River gold at 0:00 and water at 2:00 share this spot. One mid trip.
			elseif
				runeId == RUNE_BOUNTY_1
				or runeId == RUNE_BOUNTY_2
				or hornGold
				or (Fu.IsCore(bot) or not Fu.IsThereCoreNearby(1200))
			then
				local distance = dist
				if distance < bestDistance then
					bestRune = runeId
					bestDistance = distance
				end
			end
		end
	end
	return bestRune, bestDistance
end
-- One picker per rune (user call): only the ally closest to a rune spot walks onto it; the others
-- back it up from 450 toward our side. Bots grouped on the rune spots at the start and blocked
-- each other's way onto the rune (games 023-025).
local BACKUP_DIST = 450
function RuneMode.PickerSpot(id)
	local loc = GetRuneSpawnLocation(id)
	if RuneMode.IsTheClosestAlly(bot, loc) then
		return loc + RandomVector(50)
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(loc, BACKUP_DIST)
end
-- Not the picker for this rune while the picker is near it: hold the backup spot. True if it acted.
function RuneMode.BackUpPicker(id)
	local loc = GetRuneSpawnLocation(id)
	if RuneMode.IsTheClosestAlly(bot, loc) then
		return false
	end
	local pickerNear = false
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot and member:IsAlive() and GetUnitToLocationDistance(member, loc) <= 1500 then
			pickerNear = true
		end
	end
	if not pickerNear then
		return false
	end
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(loc, BACKUP_DIST)
	if GetUnitToLocationDistance(bot, spot) > 120 then
		bot:Action_MoveToLocation(spot)
	end
	doing("rune-backup")
	return true
end
function RuneMode.IsTheClosestAlly(unit, location)
	-- A passing grab took this rune over from a closer ally that ignored it (RuneRules.PassingYield).
	local take = unit._passTake
	if take ~= nil and DotaTime() < take.untilAt then
		local spot = GetRuneSpawnLocation(take.id)
		if math.abs(spot.x - location.x) < 1 and math.abs(spot.y - location.y) < 1 then
			return true
		end
	end
	local closestAlly = unit
	local closestDistance = GetUnitToLocationDistance(unit, location)
	for playerIndex = 1, 5 do
		local member = GetTeamMember(playerIndex)
		if Fu.IsValidHero(member) then
			local allyDistance = GetUnitToLocationDistance(member, location)
			if allyDistance < closestDistance then
				closestAlly = member
				closestDistance = allyDistance
			end
		end
	end
	-- Keep claim while committed so a slightly closer ally doesn't flip us back to lane.
	if closestAlly ~= unit and unit._earlyRuneCommit and GetUnitToLocationDistance(unit, location) <= 1900 then
		return true
	end
	return closestAlly == unit
end
function RuneMode.IsThereAllyWithBottle(location, radius)
	for playerIndex = 1, 5 do
		local member = GetTeamMember(playerIndex)
		if
			Fu.IsValidHero(member)
			and member ~= bot
			and GetUnitToLocationDistance(member, location) <= radius
			and member:FindItemSlot("item_bottle") >= 0
		then
			return true
		end
	end
	return false
end
function RuneMode.IsTherePosition(position, runeId, radius)
	local runeLocation = GetRuneSpawnLocation(runeId)
	for playerIndex = 1, 5 do
		local member = GetTeamMember(playerIndex)
		if Fu.IsValidHero(member) and Fu.GetPosition(member) == position and bot ~= member then
			local botDistance = GetUnitToLocationDistance(bot, runeLocation)
			local allyDistance = GetUnitToLocationDistance(member, runeLocation)
			if botDistance <= radius and allyDistance <= radius then
				return true
			end
		end
	end
	return false
end
local pingMemorySeconds = 30
function RuneMode.IsPingedByHumanPlayer(location, radius)
	for playerIndex = 1, 5 do
		local member = GetTeamMember(playerIndex)
		if Fu.IsValidHero(member) and not member:IsBot() and GetUnitToLocationDistance(member, location) <= radius then
			local ping = member:GetMostRecentPing()
			-- A sentry spot ping (#523 `!wardrec`) is no danger.
			if ping and Fu.Utils.GameStates.wardRecord ~= true then
				if
					not ping.normal_ping
					and Fu.GetDistance(ping.location, location) <= 800
					and GameTime() - ping.time < pingMemorySeconds
				then
					return true
				end
			end
		end
	end
	return false
end
function RuneMode.IsPowerRune(runeId)
	local runeType = GetRuneType(runeId)
	if
		runeType == RUNE_DOUBLEDAMAGE
		or runeType == RUNE_HASTE
		or runeType == RUNE_ILLUSION
		or runeType == RUNE_INVISIBILITY
		or runeType == RUNE_REGENERATION
		or runeType == RUNE_ARCANE
		or runeType == RUNE_SHIELD
	then
		return true
	end
	return false
end
-- For the Roshan take only: a rune that reads available on a river spot counts as power unless it is typed as a
-- bounty or water rune (game 099: an up, visible power rune read type -1; RuneRules.PowerForRoshan).
function RuneMode.PowerForRoshan(runeId)
	local runeType = GetRuneType(runeId)
	return RuneRules.PowerForRoshan(
		RuneMode.IsPowerRune(runeId),
		IsRiverRune(runeId),
		GetRuneStatus(runeId) == RUNE_STATUS_AVAILABLE,
		runeType == RUNE_BOUNTY or (RUNE_WATER ~= nil and runeType == RUNE_WATER)
	)
end
function RuneMode.IsMissing(runeId)
	if currentSecond < 52 and GetRuneStatus(runeId) == RUNE_STATUS_MISSING then
		return true
	end
	return false
end
function RuneMode.IsEnemyPickRune(runeId)
	local runeLocation = GetRuneSpawnLocation(runeId)
	if GetUnitToLocationDistance(bot, runeLocation) < 600 then
		return false
	end
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and (enemyHero:IsFacingLocation(runeLocation, 30) or GetUnitToLocationDistance(enemyHero, runeLocation) < 600)
			and GetUnitToLocationDistance(enemyHero, runeLocation)
				< GetUnitToLocationDistance(bot, runeLocation) + 300
		then
			return true
		end
	end
	return false
end
function RuneMode.IsUnitAroundLocation(location, radius)
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if
					lastSeen ~= nil
					and Fu.GetDistance(location, lastSeen.location) <= radius
					and lastSeen.time_since_seen < 1.0
				then
					return true
				end
			end
		end
	end
	return false
end
function RuneMode.GetScaledDesire(baseDesire, distance, maxDistance)
	local maxDesire = 0.92
	if distance > 2000 and (Fu.IsLateGame() or Fu.GetDistanceFromEnemyFountain(bot) < 5500) then
		maxDesire = 0.55
	elseif distance > 1200 then
		maxDesire = 0.85
	end
	local currentHp = Fu.GetHP(bot)
	local desire = Clamp(baseDesire * RemapValClamped(distance, 0, maxDistance, 1, 0.5), 0, maxDesire)
	if currentHp < 0.6 then
		desire = RemapValClamped(currentHp, 0, 0.8, 0, desire)
	end
	return desire
end
-- A rune underfoot must beat laning (cores sit at ~0.57, last-hit at 0.6).
function RuneMode.DesireForNearbyRune(desire, dist, status)
	if status == RUNE_STATUS_AVAILABLE and type(dist) == "number" and dist <= 800 then
		return math.max(desire or 0, BOT_MODE_DESIRE_ABSOLUTE)
	end
	return desire
end
-- After creeps spawn, laning desire (~0.45) fights scaled rune desire and bots oscillate
-- lane ↔ river gold/bounty. Only start a pickup when already close; once committed, stick.
function RuneMode.ApplyEarlyLaneRuneGate(desire, dist, status, tag)
	tag = tag or "gate"
	if desire == nil or desire <= 0 then
		runeWhy = tag .. "-zero"
		return desire or 0
	end
	local now = DotaTime()
	if now <= 0 or now >= 70 then
		bot._earlyRuneCommit = nil
		runeWhy = tag .. "-open"
		return desire
	end
	if status ~= RUNE_STATUS_AVAILABLE then
		bot._earlyRuneCommit = nil
		runeWhy = tag .. "-not-up"
		return BOT_MODE_DESIRE_NONE
	end
	dist = dist or 99999
	local startDist = 1050
	local stickDist = 1900
	-- The horn jungle bounty, while the lanes are still empty (first 30s): start from up to 2200.
	-- Game 023: the Dire bot for the top jungle bounty was pulled into a pre-horn fight, stood
	-- 1450-1600 away at the horn, read "bounty-wait" (start needed 1050) and the gold was left.
	if tag == "bounty" and now < 30 then
		startDist = 2200
		stickDist = 2400
	end
	if dist > stickDist then
		bot._earlyRuneCommit = nil
		runeWhy = tag .. "-far"
		return BOT_MODE_DESIRE_NONE
	end
	if (activeMode == BOT_MODE_RUNE or bot._earlyRuneCommit) and dist <= stickDist then
		bot._earlyRuneCommit = true
		runeWhy = tag .. "-stick"
		return math.max(desire, BOT_MODE_DESIRE_HIGH)
	end
	if dist > startDist then
		runeWhy = tag .. "-wait"
		return BOT_MODE_DESIRE_NONE
	end
	bot._earlyRuneCommit = true
	runeWhy = tag .. "-go"
	return math.max(desire, BOT_MODE_DESIRE_HIGH)
end
local cachedGoOutLocation = nil
function RuneMode.GetGoOutLocation()
	if cachedGoOutLocation then
		return cachedGoOutLocation
	end
	if GetTeam() == TEAM_RADIANT then
		if botPosition == 1 or botPosition == 5 then
			local candidates =
				{ Vector(526.370239, -3893.405762, 256.000000), Vector(1999.415894, -4838.790039, 256.000000) }
			cachedGoOutLocation = candidates[RandomInt(1, #candidates)]
		elseif botPosition == 2 or botPosition == 3 or botPosition == 4 then
			local candidates =
				{ Vector(-3456.702637, 649.725403, 256.000000), Vector(-1945.830322, 60.404663, 128.000000) }
			cachedGoOutLocation = candidates[RandomInt(1, #candidates)]
		end
	elseif GetTeam() == TEAM_DIRE then
		if botPosition == 1 or botPosition == 5 then
			local candidates =
				{ Vector(-1051.021973, 3384.059082, 256.000000), Vector(-2415.422119, 4641.448242, 256.000000) }
			cachedGoOutLocation = candidates[RandomInt(1, #candidates)]
		elseif botPosition == 2 or botPosition == 3 or botPosition == 4 then
			local candidates =
				{ Vector(2734.819580, -1155.105225, 256.000000), Vector(1142.979614, -337.891663, 128.000000) }
			cachedGoOutLocation = candidates[RandomInt(1, #candidates)]
		end
	end
	return cachedGoOutLocation
end
function RuneMode.CouldBlink(location)
	local blinkSlot = bot:FindItemSlot("item_blink")
	if
		bot:GetItemSlotType(blinkSlot) == ITEM_SLOT_TYPE_MAIN
		or (bot:GetUnitName() == "npc_dota_hero_antimage" or bot:GetUnitName() == "npc_dota_hero_queenofpain")
	then
		local blinkAbility = bot:GetItemInSlot(blinkSlot)
		if bot:GetUnitName() == "npc_dota_hero_antimage" then
			blinkAbility = bot:GetAbilityByName("antimage_blink")
		end
		if bot:GetUnitName() == "npc_dota_hero_queenofpain" then
			blinkAbility = bot:GetAbilityByName("queenofpain_blink")
		end
		if Fu.CanCastAbility(blinkAbility) then
			local distance = GetUnitToLocationDistance(bot, location)
			local blinkLocation = Fu.Site.GetXUnitsTowardsLocation(bot, location, 1199)
			if distance <= 500 then
				return false
			elseif distance < 1200 then
				bot:Action_UseAbilityOnLocation(blinkAbility, location)
				return true
			elseif IsLocationPassable(blinkLocation) then
				bot:Action_UseAbilityOnLocation(blinkAbility, blinkLocation)
				return true
			end
		end
	end
	return false
end
function RuneMode.IsTeamMustSaveRune(runeId)
	if GetTeam() == TEAM_DIRE then
		return runeId == RUNE_BOUNTY_1
			or runeId == RUNE_POWERUP_2
			or DotaTime() > 1 * 60 + 45 and runeId == RUNE_POWERUP_1
			or DotaTime() > 10 * 60 + 45 and runeId == RUNE_BOUNTY_2
	else
		return runeId == RUNE_BOUNTY_2
			or runeId == RUNE_POWERUP_1
			or DotaTime() > 1 * 60 + 45 and runeId == RUNE_POWERUP_2
			or DotaTime() > 10 * 60 + 45 and runeId == RUNE_BOUNTY_1
	end
end
function RuneMode.IsHumanDangerPingedRune(runeId)
	local runeLocation = GetRuneSpawnLocation(runeId)
	for playerIndex = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(playerIndex)
		if member ~= nil and member:IsAlive() and not member:IsBot() then
			local ping = member:GetMostRecentPing()
			if
				ping ~= nil
				-- A sentry spot ping (#523 `!wardrec`) is no danger.
				and Fu.Utils.GameStates.wardRecord ~= true
				and not ping.normal_ping
				and Fu.GetDistance(ping.location, runeLocation) <= 400
				and GameTime() - ping.time < 30
			then
				return true
			end
		end
	end
	return false
end
function RuneMode.IsAllyWithBottleCloser(runeId)
	local runeLocation = GetRuneSpawnLocation(runeId)
	local myDistance = GetUnitToLocationDistance(bot, runeLocation)
	for playerIndex = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(playerIndex)
		if
			member ~= nil
			and member ~= bot
			and Fu.IsValidHero(member)
			and member:FindItemSlot("item_bottle") >= 0
			and GetUnitToLocationDistance(member, runeLocation) < myDistance
		then
			return true
		end
	end
	return false
end
function RuneMode.ShouldCheckRuneStatus(runeId)
	local status = GetRuneStatus(runeId)
	return status == RUNE_STATUS_AVAILABLE or status == RUNE_STATUS_UNKNOWN
end
function RuneMode.GetLaningRuneDesire(laningRuneRange)
	local minute = math.floor(DotaTime() / 60)
	local second = DotaTime() % 60
	local isPowerRuneWindow = DotaTime() < 6 * 60
		and (minute % 2 == 1 and second >= 55 or minute % 2 == 0 and second <= 5)
	if isPowerRuneWindow then
		local powerRunes = { RUNE_POWERUP_1, RUNE_POWERUP_2 }
		local bestPowerRune = nil
		local bestPowerStatus = nil
		local bestPowerDistance = laningRuneRange
		for _, runeId in pairs(powerRunes) do
			if botPosition ~= 2 or RuneMode.SkipSecondLaningRune(runeId) or RuneMode.RuneSkipped(runeId) then
				goto continue_power
			end
			local status = GetRuneStatus(runeId)
			if
				(status == RUNE_STATUS_AVAILABLE or status == RUNE_STATUS_UNKNOWN)
				and not RuneMode.IsHumanDangerPingedRune(runeId)
				and not RuneMode.IsAllyWithBottleCloser(runeId)
			then
				local distance = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(runeId))
				if distance < bestPowerDistance then
					bestPowerRune = runeId
					bestPowerDistance = distance
					bestPowerStatus = status
				end
			end
			::continue_power::
		end
		if bestPowerRune ~= nil then
			if bot.rune and bot.rune.normal then
				bot.rune.normal.location = bestPowerRune
				bot.rune.normal.distance = bestPowerDistance
				bot.rune.normal.status = GetRuneStatus(bestPowerRune)
				bot.rune.normal.type = GetRuneType(bestPowerRune)
			end
			return RuneMode.DesireForNearbyRune(
				RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, bestPowerDistance, 3200),
				bestPowerDistance,
				bestPowerStatus
			)
		end
	end
	if botPosition >= 4 then
		local team = GetTeam()
		local bountyRune = nil
		if team == TEAM_RADIANT and botPosition == 4 or team == TEAM_DIRE and botPosition == 5 then
			bountyRune = RUNE_BOUNTY_1
		elseif team == TEAM_RADIANT and botPosition == 5 or team == TEAM_DIRE and botPosition == 4 then
			bountyRune = RUNE_BOUNTY_2
		end
		if
			bountyRune ~= nil
			and RuneMode.ShouldCheckRuneStatus(bountyRune)
			and not RuneMode.IsHumanDangerPingedRune(bountyRune)
			and not RuneMode.SkipSecondLaningRune(bountyRune)
			and not RuneMode.RuneSkipped(bountyRune)
		then
			local distance = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(bountyRune))
			if distance < laningRuneRange then
				if bot.rune and bot.rune.normal then
					bot.rune.normal.location = bountyRune
					bot.rune.normal.distance = distance
					bot.rune.normal.status = GetRuneStatus(bountyRune)
					bot.rune.normal.type = GetRuneType(bountyRune)
				end
				return RuneMode.DesireForNearbyRune(
					RuneMode.GetScaledDesire(BOT_MODE_DESIRE_VERYHIGH, distance, 3500),
					distance,
					GetRuneStatus(bountyRune)
				)
			end
		end
	end
	local bestRune = nil
	local bestDistance = laningRuneRange
	local allRunes = { RUNE_BOUNTY_1, RUNE_BOUNTY_2, RUNE_POWERUP_1, RUNE_POWERUP_2 }
	-- Not a skipped rune (game 077, 2:15-2:29: this loop kept Io's rune desire at 0.70 `why=laning` for the bottom
	-- river rune after the river-bounty-return gave up on it, and the rune Think walked him to the lane and back).
	for _, runeId in pairs(allRunes) do
		if
			RuneMode.ShouldCheckRuneStatus(runeId)
			and not RuneMode.RuneSkipped(runeId)
			and not RuneMode.IsHumanDangerPingedRune(runeId)
			and not RuneMode.IsAllyWithBottleCloser(runeId)
		then
			local distance = GetUnitToLocationDistance(bot, GetRuneSpawnLocation(runeId))
			if
				not RuneMode.SidelaneSkipsRiver(runeId, distance)
				and not RuneMode.SkipSecondLaningRune(runeId)
				and distance < bestDistance
			then
				bestRune = runeId
				bestDistance = distance
			end
		end
	end
	if bestRune ~= nil then
		if bot.rune and bot.rune.normal then
			bot.rune.normal.location = bestRune
			bot.rune.normal.distance = bestDistance
			bot.rune.normal.status = GetRuneStatus(bestRune)
			bot.rune.normal.type = GetRuneType(bestRune)
		end
		return RuneMode.DesireForNearbyRune(
			RuneMode.GetScaledDesire(BOT_MODE_DESIRE_HIGH, bestDistance, laningRuneRange),
			bestDistance,
			GetRuneStatus(bestRune)
		)
	end
	return 0
end
if SafeCall then
	local rawGetDesire = GetDesire
	local rawThink = Think
	if rawGetDesire then
		GetDesire = SafeCall(rawGetDesire, 0, "RUNE_GetDesire")
	end
	if rawThink then
		Think = SafeCall(rawThink, nil, "RUNE_Think")
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("rune.GetDesire", GetDesire)
	Think = Perf.Wrap("rune.Think", Think)
end
