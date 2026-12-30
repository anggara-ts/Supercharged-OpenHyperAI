-- Shared bot system: human orders (#222). The human's pings and chat commands become team orders for the bots.
--   * Ping tiers by count (maintainer, 2026-11-23: "1 ping = ask / 2 ping = force ally nearby ping / 3+ ping = force
--     all ally accross map"): one ping is a request (ASK: the bots check it, bots/lib/systems/human_order_rules.lua,
--     and may refuse; a bot whose mode is above the request's desire, e.g. a Roshan gather, is busy); the same ping
--     again within 3s is FORCE NEAR (every bot within 4000 or at that lane goes); a third is FORCE ALL (every bot).
--     A forced order's desire is above the team's own calls and below retreat (Rules.OrderDesire). Under a force a
--     far bot TPs at once when that is clearly faster (TravelFar). `!push top` is FORCE NEAR, `!push top all` FORCE
--     ALL. A force still queues dead, channelling and very low bots; they join when back.
--   * Replies ("response 'on my way' only when acknowledging. no reply for 'cant do'"): every bot that goes says what
--     it does once, "Pushing bot", "Attacking Medusa", "On my way" (game 077; Rules.AckKey), when it starts doing it
--     (its first obey; game 078); bots that can't go say nothing. Only when nobody goes does one bot say one short
--     reason, at most once per 30s per team, after the 3s a repeated ping has to force the order.
--   * What a ping means comes from what it is on, whatever the ping type: an enemy hero (focus in a fight, gank
--     elsewhere), an enemy building or wave near their tower (push), our building or a wave coming to ours
--     (defend), a neutral camp (one bot, a core first, clears it), Roshan, or fog (chase a hero seen there a moment
--     ago, or scout). A non-normal ping on empty ground, fog or next to an enemy wave (maintainer, 2026-12-23) is
--     "danger": the bots near it back off for a few seconds, on top of the running order (it does not replace it).
--   * The modes read the order through the hooks below: Push.GetPushDesire (push), Defend.GetDefendDesire
--     (defend), mode_farm_generic.lua (camp), mode_roshan_generic.lua (rosh), the attack override (focus target)
--     and mode_assemble_generic.lua (gank, chase, fog, group, danger, move; it also runs Tick).
-- The module is shared by the team's bots (as bots/lib/systems/role.lua is), so one order serves all of them.
--
-- Logs: [SHy-PING] t= <hero> order kind= from= via=ping|insist|chat tier=ask|force-near|force-all count= lane=
-- target= verdict=go|refuse|queue why= responders= queued= reply= replies= cands=<hero>:<answer>[/<state>]:<dist>,...
-- (danger: affected=) once per order; per bot obey ack=yes|no / queue why= / ignore why= / done why=, and <hero> said id= reply=
-- for every chat reply. A bot whose order gives way to Valve's dodge (#225): <hero> yield id= to=evasive des= evasive=
-- order= tier= (at the start, then every 3s), and <hero> resume id= after=evasive held= des= when the dodge ends. A forced bot that goes by TP prints [SHy-TRAVEL] ... for=order; a far one that walks
-- order-walk why=. A quick ping that did not chain: <human> insist-miss dist= age= kind= lane=. A ping at our
-- fountain: skip why=own-fountain near=spawn|building; the fountain building once found: fountain-building at=.
-- While `!wardrec` is on (#523): skip why=wardrec at= for every ping (a ward spot, bots/lib/systems/ward_record.lua).
-- A ping on the spot where the hero order's target just died (Rules.OnTargetDeathSpot): skip why=target-dead-spot
-- target= age= dist= at= spot=seen|last-seen|order (where his last spot came from) id=<the order>, once per ping.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local HeroDisplayNames = require(GetScriptDirectory() .. "/lib/data/hero_display_names")
-- [SHy-PING] a danger back-off's end: <hero> done id= kind=danger why=safe|timeout|retreat|dead|defend
-- dist=<from the spot> was=ok|busy:<mode>|chase (its state when pinged) held= enemy= enemyAt= (enemy heroes at the
-- spot so far), and <human> danger-after id= during= after= ... once the spot's watch ends (WatchDanger). The mode
-- it pulls the bot out of, once per mode: <hero> danger-yield id= mode= des= backoff= was= (DangerBackoff). Its one
-- reply, once per ping: <hero> danger-reply id= reply=backing-off|busy-defend|none why= dist= moved=
-- (DecideDangerReply), then the usual <hero> said id= kind=danger reply=<key>.
local ChatGuard = require(GetScriptDirectory() .. "/lib/systems/chat_guard")
local ObjectiveTravel = require(GetScriptDirectory() .. "/lib/systems/objective_travel")
local WardRecord = require(GetScriptDirectory() .. "/lib/systems/ward_record")

local Orders = {}
Orders.Rules = Rules

-- A request's desire (Rules.OrderDesire has both tiers and why): fades with HP so a retreat takes over; a bot under
-- 30% HP leaves a request (done why=low-hp); a forced order keeps it down to Rules.FORCE_MIN_HP (then it queues and
-- rejoins when healed).
Orders.DESIRE = Rules.ASK_DESIRE
Orders.LEAVE_HP = Rules.LEAVE_HP
-- A bot's think-to-think checks run at most this often for the whole team (seconds of game time).
local TICK_SECONDS = 0.2
-- A ping older than this when first read is old news (e.g. from before a reload).
local PING_FRESH_SECONDS = 2
-- A reply the chosen bot hasn't said by then is said by whichever bot runs the next tick.
local REPLY_FALLBACK_SECONDS = 1.5
-- Seconds between two replies (maintainer, game 075: "~0.5s apart").
local REPLY_GAP_SECONDS = Rules.REPLY_GAP_SECONDS

local state = {
	order = nil,
	nextId = 0,
	lastPingTime = nil,
	prevPing = nil,
	chat = nil,
	tickAt = -999,
	-- Chat replies waiting to be said, in order: { speakerId =, text =, key =, orderId =, kind =, at = }.
	replies = {},
	replyNextAt = -999,
	replySaidAt = -999,
	-- DotaTime() of the team's last "why nobody goes" line (Rules.RefusalAllowed), nil: none yet.
	refusalAt = nil,
	-- A danger ping's back-off runs beside the order (it does not replace it).
	danger = nil,
	-- The last danger ping's spot, still watched for enemy heroes for DANGER_WATCH_AFTER seconds after its back-off
	-- ended: { order =, endedAt =, untilAt =, max =, firstAt = } (WatchDanger).
	dangerAfter = nil,
	-- GameTime() of the last insist-miss line (at most one per second).
	insistMissLogAt = nil,
	-- The last hero order's target death (done why=target-dead): { x =, y =, at = GameTime(), name =, src =,
	-- orderId = }; a ping on that spot right after it is dropped (Rules.OnTargetDeathSpot).
	targetDeath = nil,
	-- Our fountain building's location once found (OwnFountainBuilding), and when it was last looked for.
	fountainBuilding = nil,
	fountainLookAt = nil,
}
Orders.state = state

local LANE_OF = { top = LANE_TOP, mid = LANE_MID, bot = LANE_BOT }
local LANE_NAME = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
local TOWERS = {
	top = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
	mid = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
	bot = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
}
-- Kinds the assemble mode carries out (push, defend, farm and rosh go through their own modes; danger runs beside
-- the order, see Orders.AssembleDesire).
local ASSEMBLE_KINDS = { focus = true, gank = true, chase = true, fog = true, move = true, group = true }
local TARGET_KINDS = { focus = true, gank = true, chase = true, fog = true }
local PUSH_MODE = {
	[LANE_TOP] = BOT_MODE_PUSH_TOWER_TOP,
	[LANE_MID] = BOT_MODE_PUSH_TOWER_MID,
	[LANE_BOT] = BOT_MODE_PUSH_TOWER_BOT,
}
local DEFEND_MODE = {
	[LANE_TOP] = BOT_MODE_DEFEND_TOWER_TOP,
	[LANE_MID] = BOT_MODE_DEFEND_TOWER_MID,
	[LANE_BOT] = BOT_MODE_DEFEND_TOWER_BOT,
}

local function Short(unit)
	if unit == nil or unit:IsNull() then
		return "-"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

local function DisplayName(unit)
	if unit == nil or unit:IsNull() then
		return ""
	end
	local unitName = unit:GetUnitName()
	local names = HeroDisplayNames[Localization.GetLocale()] or HeroDisplayNames.en
	return names[unitName] or HeroDisplayNames.en[unitName] or Short(unit)
end

local function Log(fmt, ...)
	pcall(print, string.format("[SHy-PING] t=%.0f " .. fmt, DotaTime(), ...))
end

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- Our team's heroes: bots and humans, main heroes only (GetTeamMember takes a slot 1-5).
local function Members(wantBots)
	local list = {}
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and not member:IsIllusion() and member:IsBot() == wantBots then
			list[#list + 1] = member
		end
	end
	return list
end

local function MemberById(playerId)
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:GetPlayerID() == playerId then
			return member
		end
	end
	return nil
end

-- The newest ping among the team's humans (not only the first human's).
function Orders.NewestHumanPing()
	local bestHuman, bestPing = nil, nil
	for _, human in ipairs(Members(false)) do
		local ping = human:GetMostRecentPing()
		if ping ~= nil and ping.time ~= nil and ping.time ~= 0 and (bestPing == nil or ping.time > bestPing.time) then
			bestHuman, bestPing = human, ping
		end
	end
	return bestHuman, bestPing
end

-- Our base is under siege (defend.lua Defend.GetBaseSiege, kept in Fu.Utils.GameStates.baseSiege) away from `loc`.
local function BaseSiegeAwayFrom(loc)
	local states = Fu.Utils.GameStates
	local siege = states ~= nil and states.baseSiege or nil
	if siege == nil or DotaTime() - siege.at > 10 or siege.loc == nil then
		return false
	end
	return loc == nil or Dist(siege.loc, loc) > 3000
end

local function InFight(member)
	local enemies = member:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
	local count = 0
	for _, enemy in ipairs(enemies) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			count = count + 1
		end
	end
	if count == 0 or not (member:WasRecentlyDamagedByAnyHero(2.5) or Fu.IsGoingOnSomeone(member)) then
		return false, false
	end
	local allies = member:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}
	return true, #allies < count or Fu.GetHP(member) < 0.45
end

-- Short names of the modes that make a bot busy for a request (Rules.IsBusy); push / defend carry the lane. Attack,
-- retreat and evasive maneuvers are left out: the fight and retreat states cover them, and a dodge is a moment.
local BUSY_MODE_NAMES = {}
for _, pair in ipairs({
	{ BOT_MODE_ROSHAN, "roshan" },
	{ BOT_MODE_PUSH_TOWER_TOP, "push-top" },
	{ BOT_MODE_PUSH_TOWER_MID, "push-mid" },
	{ BOT_MODE_PUSH_TOWER_BOT, "push-bot" },
	{ BOT_MODE_DEFEND_TOWER_TOP, "defend-top" },
	{ BOT_MODE_DEFEND_TOWER_MID, "defend-mid" },
	{ BOT_MODE_DEFEND_TOWER_BOT, "defend-bot" },
	{ BOT_MODE_FARM, "farm" },
	{ BOT_MODE_LANING, "laning" },
	{ BOT_MODE_RUNE, "rune" },
	{ BOT_MODE_WARD, "ward" },
	{ BOT_MODE_ITEM, "item" },
	{ BOT_MODE_OUTPOST or 26, "outpost" },
	{ BOT_MODE_TEAM_ROAM, "team-roam" },
	{ BOT_MODE_ROAM, "roam" },
	{ BOT_MODE_DEFEND_ALLY, "ally-defend" },
	{ BOT_MODE_SECRET_SHOP, "shop" },
	{ BOT_MODE_SIDE_SHOP, "shop" },
	{ BOT_MODE_ASSEMBLE, "assemble" },
}) do
	if pair[1] ~= nil then
		BUSY_MODE_NAMES[pair[1]] = pair[2]
	end
end

-- The mode that carries out an order of this kind (lane), or nil.
local function OrderMode(order)
	if order == nil then
		return nil
	elseif order.kind == "push" then
		return PUSH_MODE[LANE_OF[order.lane or ""] or -1]
	elseif order.kind == "defend" then
		return DEFEND_MODE[LANE_OF[order.lane or ""] or -1]
	elseif order.kind == "rosh" then
		return BOT_MODE_ROSHAN
	elseif order.kind == "farm" then
		return BOT_MODE_FARM
	elseif ASSEMBLE_KINDS[order.kind] then
		return BOT_MODE_ASSEMBLE
	end
	return nil
end

-- The mode that keeps `member` from a request (its active mode's desire above the request's, Rules.IsBusy), or nil.
-- A bot is not busy with the mode that carries out the human's current order for it; a bot still listed for that
-- order but held by another mode (game 078: Largo, obeying a camp ping, taken by the Roshan gather) is.
-- wantMode: the mode of the order being asked for; a bot already in it is not busy (#306, game 095 t=1866: a Roshan
-- ping during the bots' own Roshan gather was refused `reply=busy-roshan`), it joins.
local function BusyMode(member, wantMode)
	local order = state.order
	local entry = order ~= nil and order.bots[member:GetPlayerID()] or nil
	local orderMode = nil
	if entry ~= nil and entry.state == "obey" then
		orderMode = BUSY_MODE_NAMES[OrderMode(order) or -1]
	end
	local name = BUSY_MODE_NAMES[member:GetActiveMode()]
	if wantMode ~= nil and name ~= nil and name == BUSY_MODE_NAMES[wantMode] then
		return nil
	end
	if not Rules.IsBusy(name, member:GetActiveModeDesire(), Orders.DESIRE, orderMode) then
		return nil
	end
	return name
end

local function BotState(member, wantMode)
	local alive = member:IsAlive()
	local inFight, losing = false, false
	if alive then
		inFight, losing = InFight(member)
	end
	local states = Fu.Utils.GameStates
	local siege = states ~= nil and states.baseSiege or nil
	local holdingBase = alive
		and Fu.IsDefending(member)
		and siege ~= nil
		and DotaTime() - siege.at <= 10
		and siege.loc ~= nil
		and GetUnitToLocationDistance(member, siege.loc) < 3000
	return Rules.BotState({
		alive = alive,
		hp = alive and Fu.GetHP(member) or 0,
		retreating = alive and Fu.IsRetreating(member),
		inFight = inFight,
		losing = losing,
		holdingBase = holdingBase,
		busy = alive and BusyMode(member, wantMode) or nil,
	})
end

-- A bot within this distance of the ordered lane's path stands "on" it (force near takes it), outside both bases
-- (every lane's path starts at the Ancients, so a bot in a base is near all three). Map estimates.
local ON_LANE_DISTANCE = 1200
local ON_LANE_MIN_AMOUNT, ON_LANE_MAX_AMOUNT = 0.15, 0.85

local function Candidates(loc, laneName, wantMode)
	local list = {}
	for _, member in ipairs(Members(true)) do
		local alive = member:IsAlive()
		local onLane = false
		if alive and laneName ~= nil and LANE_OF[laneName] ~= nil then
			local along = GetAmountAlongLane(LANE_OF[laneName], member:GetLocation())
			onLane = along ~= nil
				and along.distance ~= nil
				and along.distance <= ON_LANE_DISTANCE
				and (along.amount or 0) >= ON_LANE_MIN_AMOUNT
				and (along.amount or 1) <= ON_LANE_MAX_AMOUNT
		end
		list[#list + 1] = {
			id = member:GetPlayerID(),
			unit = member,
			dist = alive and GetUnitToLocationDistance(member, loc) or math.huge,
			state = BotState(member, wantMode),
			core = Fu.IsCore(member),
			lane = LANE_NAME[member:GetAssignedLane()],
			hp = alive and Fu.GetHP(member) or 0,
			channeling = alive and member:IsChanneling(),
			onLane = onLane,
			-- A chase, not a trade (Rules.Answer: an X-ping pulls it off): going on someone, not hit by a hero lately
			-- (the same 2.5 s InFight reads).
			chasing = alive and Fu.IsGoingOnSomeone(member) and not member:WasRecentlyDamagedByAnyHero(2.5),
		}
	end
	return list
end

-- A queued bot's state for Rules.ForceRejoin.
local function ForceFacts(member)
	local alive = member:IsAlive()
	return {
		state = alive and "ok" or "dead",
		hp = alive and Fu.GetHP(member) or 0,
		channeling = alive and member:IsChanneling(),
	}
end

-- The nearest lane building of `team` within `radius` of `loc`: building, distance, lane, tier.
local function NearestBuilding(listType, loc, radius)
	local best, bestDist, bestLane, bestTier = nil, radius, nil, nil
	for _, building in pairs(GetUnitList(listType) or {}) do
		if building ~= nil and not building:IsNull() and building:IsAlive() then
			local lane, tier = Rules.BuildingInfo(building:GetUnitName())
			if lane ~= nil then
				local dist = GetUnitToLocationDistance(building, loc)
				if dist <= bestDist then
					best, bestDist, bestLane, bestTier = building, dist, lane, tier
				end
			end
		end
	end
	if best == nil then
		return nil
	end
	return best, bestDist, bestLane, bestTier
end

local function NearestLane(loc)
	local bestLane, bestDist = "mid", math.huge
	for laneName, lane in pairs(LANE_OF) do
		local along = GetAmountAlongLane(lane, loc)
		if along ~= nil and along.distance ~= nil and along.distance < bestDist then
			bestLane, bestDist = laneName, along.distance
		end
	end
	return bestLane
end

local function IsLaneCreep(unit)
	local unitName = unit:GetUnitName()
	return string.find(unitName, "creep_goodguys") ~= nil
		or string.find(unitName, "creep_badguys") ~= nil
		or string.find(unitName, "siege") ~= nil
end

local function AllyFightingNear(enemy)
	local enemyLoc = enemy:GetLocation()
	local allies = Fu.GetAlliesNearLoc(enemyLoc, 1200) or {}
	if #allies == 0 then
		return false
	end
	if enemy:WasRecentlyDamagedByAnyHero(3) then
		return true
	end
	for _, ally in ipairs(allies) do
		if Fu.IsValidHero(ally) and ally:WasRecentlyDamagedByAnyHero(3) then
			return true
		end
	end
	return false
end

local function VisibleEnemyHero(loc, radius, playerId)
	local best, bestDist = nil, radius
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and enemy:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemy)
			and (playerId == nil or enemy:GetPlayerID() == playerId)
		then
			local dist = GetUnitToLocationDistance(enemy, loc)
			if dist <= bestDist then
				best, bestDist = enemy, dist
			end
		end
	end
	return best
end

-- Facts about a ping spot for Rules.Classify, and what was found there.
function Orders.ReadSpot(loc, normal)
	local facts = { normal = normal, visible = IsLocationVisible(loc) }
	local found = {}
	local enemy = VisibleEnemyHero(loc, Rules.HERO_RADIUS)
	if enemy ~= nil then
		facts.enemyHero = true
		facts.enemyHeroInFight = AllyFightingNear(enemy)
		found.target, found.targetId = enemy, enemy:GetPlayerID()
	end
	local roshLoc = Fu.GetCurrentRoshanLocation()
	if roshLoc ~= nil and Dist(roshLoc, loc) <= Rules.ROSHAN_RADIUS then
		facts.roshan = true
	end
	local enemyBuilding, enemyDist, enemyLane, enemyTier =
		NearestBuilding(UNIT_LIST_ENEMY_BUILDINGS, loc, Rules.ENEMY_BUILDING_RADIUS)
	local ourBuilding, ourDist, ourLane, ourTier =
		NearestBuilding(UNIT_LIST_ALLIED_BUILDINGS, loc, Rules.OUR_BUILDING_RADIUS)
	facts.enemyBuildingDist, facts.ourBuildingDist = enemyDist, ourDist
	found.enemyBuilding, found.enemyLane, found.enemyTier = enemyBuilding, enemyLane, enemyTier
	found.ourBuilding, found.ourLane, found.ourTier = ourBuilding, ourLane, ourTier
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if Fu.IsValid(creep) and IsLaneCreep(creep) and GetUnitToLocationDistance(creep, loc) <= Rules.WAVE_RADIUS then
			local ourAncient, theirAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
			if ourAncient ~= nil and theirAncient ~= nil then
				local toOurs = GetUnitToUnitDistance(creep, ourAncient)
				local toTheirs = GetUnitToUnitDistance(creep, theirAncient)
				facts.waveSide = toTheirs < toOurs and "theirs" or "ours"
				found.waveLane, found.waveSide = NearestLane(loc), facts.waveSide
			end
			break
		end
	end
	local camps = {}
	local spawners = {}
	for _, spawner in pairs(GetNeutralSpawners() or {}) do
		if spawner ~= nil and spawner.location ~= nil then
			camps[#camps + 1] = { x = spawner.location.x, y = spawner.location.y }
			spawners[#spawners + 1] = spawner
		end
	end
	local campIndex, campDist = Rules.NearestCamp(camps, loc.x, loc.y)
	if campIndex ~= nil then
		facts.campDist = campDist
		found.camp = spawners[campIndex]
	end
	if not facts.visible then
		for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
			if IsHeroAlive(playerId) then
				local info = GetHeroLastSeenInfo(playerId)
				local seen = info ~= nil and info[1] or nil
				if
					seen ~= nil
					and seen.location ~= nil
					and seen.time_since_seen <= Rules.CHASE_SEEN_SECONDS
					and Dist(seen.location, loc) <= Rules.CHASE_RADIUS
				then
					facts.recentEnemySeen = true
					found.targetId = found.targetId or playerId
					found.seenAgo = seen.time_since_seen
					break
				end
			end
		end
	end
	return facts, found
end

-- Enemy heroes not seen for 10s+ (for the scout's wait rule).
local function MissingEnemies()
	local missing = 0
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if seen == nil or seen.time_since_seen >= 10 then
				missing = missing + 1
			end
		end
	end
	return missing
end

-- Chat: every bot that answers an order says its own line, REPLY_GAP_SECONDS apart (maintainer, game 075); a line
-- its bot hasn't said REPLY_FALLBACK_SECONDS after it is due (a dead bot does not think) is said by whichever bot
-- runs the next tick. The team's repeat filter (bots/lib/systems/chat_guard.lua) is skipped: every bot that goes says
-- the same short line for its order ("Pushing bot"; maintainer, game 077), and the filter would drop all but one.
local function Say(bot, text)
	local chat = ChatGuard.originalChat or bot.ActionImmediate_Chat
	pcall(chat, bot, text, false)
end

-- The enemy hero an order is on, by display name: its unit, or (a chase into the fog has only the player ID) the
-- hero picked by that player; nil when the order is on no hero.
local function TargetName(order)
	if order.target ~= nil and not order.target:IsNull() then
		return DisplayName(order.target)
	end
	if order.targetId == nil then
		return nil
	end
	local ok, unitName = pcall(GetSelectedHeroName, order.targetId)
	if not ok or type(unitName) ~= "string" or unitName == "" then
		return nil
	end
	local names = HeroDisplayNames[Localization.GetLocale()] or HeroDisplayNames.en
	return names[unitName] or HeroDisplayNames.en[unitName] or (string.gsub(unitName, "npc_dota_hero_", ""))
end

-- The reply key and fill-ins for a bot's "what I do" line (Rules.AckKey): the order's lane and the enemy hero.
local function AckLine(order)
	local target = TargetName(order)
	return Rules.AckKey(order.kind, order.lane, target ~= nil), { lane = order.lane, target = target }
end

local function ReplyText(key, human, seconds, extra)
	return Lines.Get(Localization.GetLocale(), key, DisplayName(human), seconds, extra)
end

-- A reply line in the team's chat language (`!sp`), for a mode file that answers by itself (Roshan's too-weak: #306,
-- game 095 32:05 printed the English line under `!sp id`).
function Orders.Line(key)
	return Lines.Get(Localization.GetLocale(), key, "", 0, nil)
end

-- `delay`: seconds to hold the line (a refusal waits for a repeated ping that would force the order). `extra`: the
-- fill-ins of a "what I do" line (AckLine), or nil.
local function QueueReply(orderId, kind, speakerId, key, human, seconds, delay, extra)
	local now = GameTime()
	local at = math.max(now + (delay or 0), state.replyNextAt)
	state.replyNextAt = at + REPLY_GAP_SECONDS
	local reply = {
		speakerId = speakerId,
		key = key,
		orderId = orderId or 0,
		kind = kind or "-",
		text = ReplyText(key, human, seconds, extra),
		at = at,
	}
	if Rules.IsRefusalKey(key) then
		-- Counts for the team's limit now; restored if the line is dropped unsaid (DropRefusals).
		reply.prevRefusalAt = state.refusalAt
		state.refusalAt = DotaTime()
	end
	state.replies[#state.replies + 1] = reply
end

-- A plain line from `speakerId`, in the same queue (spacing and fallback speaker) as the order replies: the `!wardrec`
-- answers (#523). Its key "wardrec" is no refusal (Rules.IsRefusalKey), so it neither counts for the team's refusal
-- limit nor is dropped by a forced order.
local function QueueText(speakerId, text)
	local at = math.max(GameTime(), state.replyNextAt)
	state.replyNextAt = at + REPLY_GAP_SECONDS
	state.replies[#state.replies + 1] =
		{ speakerId = speakerId, key = "wardrec", orderId = 0, kind = "wardrec", text = text, at = at }
end

-- A repeated ping forced the order: the reasons not said yet are dropped (the bots go after all).
local function DropRefusals()
	local kept, nextAt = {}, -999
	for _, reply in ipairs(state.replies) do
		if Rules.IsRefusalKey(reply.key) then
			state.refusalAt = reply.prevRefusalAt
			Log("- drop id=%d kind=%s reply=%s why=forced", reply.orderId, reply.kind, reply.key)
		else
			kept[#kept + 1] = reply
			nextAt = math.max(nextAt, reply.at + REPLY_GAP_SECONDS)
		end
	end
	state.replies = kept
	state.replyNextAt = nextAt
end

local function SayPendingReply(bot)
	local now = GameTime()
	if #state.replies == 0 or (now < state.replySaidAt + REPLY_GAP_SECONDS and now >= state.replySaidAt) then
		return
	end
	local botId = bot:GetPlayerID()
	for i, reply in ipairs(state.replies) do
		if now >= reply.at and (botId == reply.speakerId or now - reply.at > REPLY_FALLBACK_SECONDS) then
			table.remove(state.replies, i)
			state.replySaidAt = now
			Say(bot, reply.text)
			Log(
				"%s said id=%d kind=%s reply=%s%s",
				Short(bot),
				reply.orderId,
				reply.kind,
				reply.key,
				botId ~= reply.speakerId and (" for=" .. Short(MemberById(reply.speakerId))) or ""
			)
			return
		end
	end
end

local function NamesOf(ids)
	local names = {}
	for _, id in ipairs(ids) do
		names[#names + 1] = Short(MemberById(id))
	end
	return #names > 0 and table.concat(names, ",") or "-"
end

local function LogDone(order, entry, why)
	-- A danger back-off also prints how far the bot got from the spot (#222: did it move?).
	-- Since 2026-12-23 (maintainer: "let's try that for now, whether 6s/1500 unit is too long/late") also how long it
	-- backed off (held=) and the most enemy heroes seen within DANGER_RADIUS of the spot so far (enemy=, enemyAt=
	-- seconds after the ping, -1: none); the spot stays watched after the back-off (danger-after, WatchDanger).
	local extra = ""
	if order.kind == "danger" and entry.unit ~= nil and not entry.unit:IsNull() and entry.unit:IsAlive() then
		extra = string.format(
			" dist=%.0f was=%s",
			GetUnitToLocationDistance(entry.unit, order.loc),
			tostring(entry.was or "-")
		)
	end
	if order.kind == "danger" then
		extra = extra
			.. string.format(
				" held=%.1f enemy=%d enemyAt=%.1f",
				DotaTime() - order.startedAt,
				order.enemyMax or 0,
				order.enemyAt or -1
			)
	end
	Log("%s done id=%d kind=%s why=%s%s", Short(entry.unit), order.id, order.kind, why, extra)
end

-- How long a danger spot stays watched after its back-off ended (WatchDanger): an enemy hero showing up there only
-- after the bots came back says the back-off was too short; none during or after, maybe too long or too far.
local DANGER_WATCH_AFTER = Rules.DANGER_SECONDS

-- The watch after a danger ping's back-off: [SHy-PING] <human> danger-after id= during=<most enemy heroes seen within
-- DANGER_RADIUS during the back-off> duringAt= after=<most seen in the DANGER_WATCH_AFTER s after it> afterAt=<seconds
-- after the back-off ended, -1: none> held=<the back-off's length>.
local function LogDangerAfter(watch)
	local order = watch.order
	Log(
		"%s danger-after id=%d during=%d duringAt=%.1f after=%d afterAt=%.1f held=%.1f",
		Short(order.from),
		order.id,
		order.enemyMax or 0,
		order.enemyAt or -1,
		watch.max,
		watch.firstAt or -1,
		watch.endedAt - order.startedAt
	)
end

-- Visible enemy heroes (not illusions) within DANGER_RADIUS of `loc`. Reads only their location.
local function EnemyHeroesNear(loc)
	local count = 0
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and enemy:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToLocationDistance(enemy, loc) <= Rules.DANGER_RADIUS
		then
			count = count + 1
		end
	end
	return count
end

-- Every order tick (KeepOrder, TICK_SECONDS): counts the enemy heroes at the running danger spot (order.enemyMax,
-- order.enemyAt) and at the last one after its back-off, and prints danger-after when that watch ends.
local function WatchDanger(now)
	local order = state.danger
	if order ~= nil and order.loc ~= nil then
		local count = EnemyHeroesNear(order.loc)
		order.enemyMax = math.max(order.enemyMax or 0, count)
		if count > 0 and order.enemyAt == nil then
			order.enemyAt = now - order.startedAt
		end
	end
	local watch = state.dangerAfter
	if watch ~= nil then
		local count = EnemyHeroesNear(watch.order.loc)
		watch.max = math.max(watch.max, count)
		if count > 0 and watch.firstAt == nil then
			watch.firstAt = now - watch.endedAt
		end
		if now >= watch.untilAt then
			state.dangerAfter = nil
			LogDangerAfter(watch)
		end
	end
end

-- A danger ping's back-off ended (every bot left it, or Finish): its spot is watched for DANGER_WATCH_AFTER more
-- seconds (WatchDanger). A watch still running for an earlier ping is printed first.
local function StartDangerWatch(order)
	if order == nil or order.loc == nil then
		return
	end
	if state.dangerAfter ~= nil then
		LogDangerAfter(state.dangerAfter)
	end
	local now = DotaTime()
	state.dangerAfter = { order = order, endedAt = now, untilAt = now + DANGER_WATCH_AFTER, max = 0 }
end

-- A danger ping's one reply (Rules.DangerReply; maintainer, 2026-12-24: "make bot reply when X-pinged"), decided once
-- per ping: at the start when the ping asks nobody, on the order ticks while bots back off, and when the back-off ends
-- (`ended`). Not when a newer danger ping replaces it (that ping answers) or `!stop` cancels it. The line goes through
-- the reply queue (QueueReply); its speaker joins the chain's acked bots, so a repeated X-ping is not answered again.
-- Logs once per ping: [SHy-PING] <hero|-> danger-reply id= reply=<key>|none why=moved|busy|chain|nobody|limit
-- dist=<the speaker's, from the spot when pinged> moved=<bots that backed off so far>.
local function DecideDangerReply(order, ended)
	if order == nil or order.kind ~= "danger" or order.reply ~= nil then
		return
	end
	local moved, defenders, pending = {}, {}, 0
	for id, entry in pairs(order.bots) do
		if entry.moved then
			moved[#moved + 1] = { id = id, dist = entry.dist }
		elseif entry.state == "obey" then
			pending = pending + 1
		elseif entry.defendState ~= nil then
			defenders[#defenders + 1] = { id = id, dist = entry.dist, state = entry.defendState }
		end
	end
	for _, defender in ipairs(order.defenders or {}) do
		defenders[#defenders + 1] = defender
	end
	local reply, why = Rules.DangerReply({
		moved = moved,
		pending = pending,
		defenders = defenders,
		firstMoveAt = order.firstMoveAt,
		now = DotaTime(),
		ended = ended,
		chainReplied = next(order.acked or {}) ~= nil,
		lastRefusalAt = state.refusalAt,
	})
	if reply == "wait" then
		return
	end
	order.reply = reply ~= nil and reply.key or "none"
	local speaker, dist = nil, nil
	if reply ~= nil then
		order.acked = order.acked or {}
		order.acked[reply.id] = true
		QueueReply(order.id, order.kind, reply.id, reply.key, order.from, nil, nil, { lane = reply.lane })
		speaker = MemberById(reply.id)
		for _, item in ipairs(why == "moved" and moved or defenders) do
			if item.id == reply.id then
				dist = item.dist
			end
		end
	end
	Log(
		"%s danger-reply id=%d reply=%s why=%s dist=%s moved=%d",
		Short(speaker),
		order.id,
		order.reply,
		tostring(why),
		dist ~= nil and string.format("%.0f", dist) or "-",
		#moved
	)
end

local function Finish(slot, why)
	local order = state[slot]
	if order == nil then
		return
	end
	state[slot] = nil
	if slot == "danger" then
		StartDangerWatch(order)
	end
	for _, entry in pairs(order.bots) do
		if entry.state == "obey" or entry.state == "queue" then
			entry.state = "done"
			LogDone(order, entry, why)
		end
	end
end

local function EndOrder(why)
	Finish("order", why)
end
Orders.EndOrder = EndOrder

local function LeaveOrder(order, entry, why)
	entry.state = "done"
	LogDone(order, entry, why)
	for _, other in pairs(order.bots) do
		if other.state == "obey" or other.state == "queue" then
			return
		end
	end
	if state.order == order then
		state.order = nil
	elseif state.danger == order then
		state.danger = nil
		DecideDangerReply(order, true)
		StartDangerWatch(order)
	end
end

-- Nobody can go: the nearest bot and why it can't (dead bots: the first one back), from Rules.PickResponders'
-- decisions.
local function NearestRefuser(decisions, unitById)
	local nearest = nil
	for _, d in ipairs(decisions) do
		local unit = unitById[d.id]
		if unit ~= nil then
			if nearest == nil or d.dist < nearest.dist then
				nearest = d
			elseif
				d.dist == math.huge
				and nearest.dist == math.huge
				and unit:GetRespawnTime() < unitById[nearest.id]:GetRespawnTime()
			then
				nearest = d
			end
		end
	end
	if nearest == nil then
		return nil
	end
	-- A bot busy with a team call says that call (game 078: "Going Roshan" for a Roshan gather), with its lane for a
	-- push or defend (Rules.BusyKey).
	local key = Rules.BusyKey(nearest.state)
	if
		nearest.state == "dead"
		or nearest.state == "low-hp"
		or nearest.state == "retreat"
		or nearest.state == "base"
	then
		key = nearest.state
	end
	local seconds = nearest.state == "dead" and unitById[nearest.id]:GetRespawnTime() or nil
	local lane = type(nearest.state) == "string" and nearest.state:match("^busy:%a+%-(%a+)$") or nil
	return { id = nearest.id, key = key, seconds = seconds, lane = LANE_OF[lane or ""] ~= nil and lane or nil }
end

-- How long until `unit` can be at `loc` (a dead bot: its respawn, then the walk from the fountain, roughly).
local function EtaOf(unit, loc)
	if unit == nil or unit:IsNull() then
		return 0
	end
	if not unit:IsAlive() then
		return (unit:GetRespawnTime() or 0) + 20
	end
	return ObjectiveTravel.Eta(unit, loc)
end

-- Is the living team strong enough for a Roshan order (Rules.RoshanPower, #306; maintainer, 2026-12-27)? The team's
-- own reads on the allies that could join, as the Roshan mode's take (TakeTimeNeeded / AllyShouldJoin there): living
-- heroes, not illusions, at 45% HP or more (Huskar at any HP), not held at our Ancient by an enemy hero there; bots
-- wherever they are (a forced order brings them all), a human when he made the order or stands at the pit. Their
-- damage: Fu.HasEnoughDPSForRoshan; their tanking: RoshanRules.GroupFit with the inputs mode_roshan_generic.lua's
-- GroupFitAt gives it (Roshan's last seen damage on a hero, GameStates.roshDpsSeen, else RoshanRules.FALLBACK_DPS; his
-- HP 6000 + 130 per minute, times his ratio seen now or within 10 s). Not checked while Roshan is being hit (and, for
-- the bots' own question, while a Roshan order runs). Logs `[SHy-ROSH] t= <hero> human-order-power ok=` once per
-- Roshan order (not when `quiet`: the bots' own
-- Roshan question reads it before asking, Orders.RoshanPower); its errand= names the bots counted while on a short
-- errand (Rules.IsErrand, #306 round 9). Returns true / false / nil (Rules.RoshanPower), its why
-- and the numbers { dps =, need =, tank =, half =, n = }.
-- `goers` (an order's check; nil: the whole team, the bots' own question): the player IDs of the bots that go, its
-- responders and queued bots (live game 86ce16f, 25:54: the check counted all five, the ping went with two of them,
-- and the pit's fit dropped the take 9 s later, tank-short n=2). While a Roshan order runs (a second ping) the take's
-- real group counts too: the running order's bots and the bots in the Roshan mode within ROSH_TAKE_RANGE of the pit
-- (the group the timeout carry reads, maintainer 2026-12-29). Only a take that hits Roshan already is not checked here
-- (a fighting group is hurt by him; the pit's own fit decides). group= on the log line: goers | take | team.
local ROSH_TAKE_RANGE = 2500
-- The goers of an order (Orders.Start): the responders and the queued bots, as a set of player IDs.
local function GoerSet(obey, queue)
	local set = {}
	for _, list in ipairs({ obey or {}, queue or {} }) do
		for _, id in ipairs(list) do
			set[id] = true
		end
	end
	return set
end
local function RoshanPower(human, tickBot, via, tier, quiet, goers)
	local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
	local RoshanSpells = require(GetScriptDirectory() .. "/lib/systems/roshan_spells")
	local states = Fu.Utils.GameStates or {}
	local pit = Fu.GetCurrentRoshanLocation()
	local ancient = GetAncient(GetTeam())
	local ancientHeld = ancient ~= nil and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2500) >= 1
	local heroes, members, names = {}, {}, {}
	-- errand: the bots counted while on a short errand (Rules.IsErrand: rune, ward, item, shop), "<hero>:<mode>".
	local errands = {}
	local groupDps, spellDps = 0, 0
	-- A Roshan order runs already (the human pings again while the team walks or hits him).
	local current = state.order
	local orderRuns = current ~= nil and current.kind == "rosh"
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(slot)
		local joins = ally ~= nil and ally:IsAlive() and ally:IsHero() and not ally:IsIllusion()
		if joins and ally:GetUnitName() ~= "npc_dota_hero_huskar" and Fu.GetHP(ally) < 0.45 then
			joins = false
		end
		if joins and ancientHeld and GetUnitToUnitDistance(ally, ancient) < 2500 then
			joins = false
		end
		if joins and goers ~= nil and not Orders.IsHumanUnit(ally) and not goers[ally:GetPlayerID()] then
			local entry = orderRuns and current.bots[ally:GetPlayerID()] or nil
			joins = entry ~= nil and (entry.state == "obey" or entry.state == "queue")
			if not joins and orderRuns and pit ~= nil and ally:GetActiveMode() == BOT_MODE_ROSHAN then
				joins = GetUnitToLocationDistance(ally, pit) <= ROSH_TAKE_RANGE
			end
			-- A bot on a short errand still counts as coming (round 9, maintainer 2026-12-28).
			if not joins then
				joins = Rules.IsErrand(BUSY_MODE_NAMES[ally:GetActiveMode()])
			end
		end
		if joins and Orders.IsHumanUnit(ally) then
			joins = RoshanRules.HumanCounts(
				ally == human,
				pit ~= nil and GetUnitToLocationDistance(ally, pit) <= RoshanRules.HUMAN_AT_PIT_RANGE
			)
		end
		if joins then
			heroes[#heroes + 1] = ally
			local secondsPerAttack = ally:GetSecondsPerAttack()
			if secondsPerAttack ~= nil and secondsPerAttack > 0 then
				groupDps = groupDps + ally:GetAttackDamage() / secondsPerAttack
			end
			spellDps = spellDps + RoshanSpells.SpellDps(ally)
			members[#members + 1] = {
				hp = ally:GetHealth(),
				maxHp = ally:GetMaxHealth(),
				roshDps = states.roshDpsSeen or RoshanRules.FALLBACK_DPS,
			}
			names[#names + 1] = string.format("%s:%.2f", Short(ally), Fu.GetHP(ally))
			local modeName = not Orders.IsHumanUnit(ally) and BUSY_MODE_NAMES[ally:GetActiveMode()] or nil
			if Rules.IsErrand(modeName) then
				errands[#errands + 1] = Short(ally) .. ":" .. modeName
			end
		end
	end
	local dpsOk, dps, needDps = Fu.HasEnoughDPSForRoshan(heroes)
	local roshMax = 6000 + 130 * math.max(0, DotaTime() / 60)
	-- Roshan's HP: seen now (the Roshan mode's handle, GameStates.roshHandle), else its memory of the last 10 s. Under a
	-- human's order the mode returns before it refreshes that memory, so the handle comes first.
	local ratio = nil
	local roshan = states.roshHandle
	if Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		ratio = roshan:GetHealth() / math.max(1, roshan:GetMaxHealth())
		roshMax = roshan:GetMaxHealth()
	else
		local seen = (states.roshSeenHp or {})[GetTeam()]
		ratio = (seen ~= nil and DotaTime() - (seen.at or -999) <= 10) and seen.ratio or nil
	end
	local fitOk, fitWhy, numbers = RoshanRules.GroupFit({
		members = members,
		groupDps = groupDps,
		spellDps = spellDps,
		roshHp = roshMax * (ratio or 1),
		roshMax = roshMax,
	})
	numbers = numbers or {}
	-- Not checked while Roshan is being hit; the bots' own question (no goers) also not while a Roshan order runs.
	local beingHit = ratio ~= nil and ratio < Rules.RUNNING_ROSHAN_HP
	local ok, why = Rules.RoshanPower({
		-- Nobody can join is a real answer (too weak); joiners whose damage reads 0 are not (the API gave nothing).
		known = #members == 0 or groupDps > 0,
		running = beingHit or (goers == nil and orderRuns),
		dpsOk = dpsOk,
		fitOk = fitOk,
	})
	local info =
		{ dps = dps or 0, need = needDps or 0, tank = numbers.tank or 0, half = numbers.half or 0, n = #members }
	if quiet then
		return ok, why, info
	end
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s human-order-power ok=%s why=%s via=%s tier=%s dps=%.0f need=%.0f tank=%.0f half=%.0f avg=%.2f n=%d order=%s group=%s fit=%s roshHp=%s members=%s errand=%s",
			DotaTime(),
			Short(tickBot),
			ok == nil and "skip" or (ok and "yes" or "no"),
			why,
			tostring(via),
			tostring(tier),
			dps or 0,
			needDps or 0,
			numbers.tank or 0,
			numbers.half or 0,
			numbers.avg or 0,
			#members,
			orderRuns and "rosh" or "-",
			goers == nil and "team" or (orderRuns and "take" or "goers"),
			tostring(fitWhy),
			ratio ~= nil and string.format("%.2f", ratio) or "-",
			#names > 0 and table.concat(names, ",") or "-",
			#errands > 0 and table.concat(errands, ",") or "-"
		)
	)
	return ok, why, info
end

-- The same power read for the bots' own Roshan question (#306, roshan_invite.lua: no question when the living team is
-- too weak), with no log line of its own. human: a living human of the team (he counts as a joiner, as when he answers).
function Orders.RoshanPower(human, tickBot)
	return RoshanPower(human, tickBot, "invite", "ask", true)
end

-- The human who made the team's Roshan order (Orders.TeamRoshCall), or nil: RoshanGather counts him as coming (#306
-- game 273).
function Orders.TeamRoshHuman()
	if Orders.TeamRoshCall() == false then
		return nil
	end
	return state.order.from
end

-- Is the living team strong enough for a Tormentor order at `loc` (Rules.TormentorPower, #306; maintainer, 2026-12-27:
-- "they may reject if too weak (excluding the dead ones)")? The Tormentor mode's two gates on the allies that would
-- come: living heroes, not illusions, not held at our Ancient by an enemy hero there; bots over
-- Rules.TORMENTOR_JOIN_HP, the human who made the order, another human only within 1600 of `loc`. Their cores'
-- right-click damage now, weighted by damage rank (Rules.TormentorCoreDamage, Rules.TormentorRankedDamage; game 273)
-- and their count by the kill time (Rules.TormentorAlliesOk;
-- the first take: no ally has a tormentor_kill_time or tormentor_taken_at yet). Not checked while a Tormentor order
-- runs or one of ours hits the Tormentor. Logs `[SHy-TORMENTOR] t= <hero> human-order-power ok=` once per Tormentor
-- order (not when `quiet`: Orders.TormentorPower). Returns true / false / nil, its why and { damage =, need =, n =,
-- cores = }.
-- `recheck` (Orders.RecheckPower): the running order's own bot is back after low HP, so the running order does not
-- skip the read (only a take that hits the Tormentor does).
local function TormentorPower(human, tickBot, loc, via, tier, quiet, recheck)
	local ancient = GetAncient(GetTeam())
	local ancientHeld = ancient ~= nil and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2500) >= 1
	local n, cores, damage, firstTake, hitting = 0, 0, 0, true, false
	-- names: members= (hero:hp:raw reading, 0 for a support); readings: the cores' raw readings, ranked below.
	local names, readings = {}, {}
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(slot)
		if ally ~= nil then
			if (ally.tormentor_kill_time or 0) > 0 or (ally.tormentor_taken_at or 0) > 0 then
				firstTake = false
			end
			local joins = ally:IsAlive() and ally:IsHero() and not ally:IsIllusion()
			if joins and Fu.IsTormentor(ally:GetAttackTarget()) then
				hitting = true
			end
			local isHuman = joins and Orders.IsHumanUnit(ally)
			if joins and not isHuman and Fu.GetHP(ally) <= Rules.TORMENTOR_JOIN_HP then
				joins = false
			end
			if joins and ancientHeld and GetUnitToUnitDistance(ally, ancient) < 2500 then
				joins = false
			end
			if joins and isHuman and ally ~= human then
				joins = loc ~= nil and GetUnitToLocationDistance(ally, loc) <= 1600
			end
			if joins then
				n = n + 1
				local part = 0
				if Fu.IsCore(ally) then
					cores = cores + 1
					part = Rules.TormentorCoreDamage(ally:GetAttackDamage(), ally:GetAttackSpeed())
					readings[#readings + 1] = { name = Short(ally), damage = part }
				end
				names[#names + 1] = string.format("%s:%.2f:%.0f", Short(ally), Fu.GetHP(ally), part)
			end
		end
	end
	local ranked
	damage, ranked = Rules.TormentorRankedDamage(readings)
	local current = state.order
	local orderRuns = current ~= nil and current.kind == "tormentor"
	local ok, why = Rules.TormentorPower({
		-- No core comes is a real answer (too weak); cores whose damage reads 0 are not (the API gave nothing).
		known = cores == 0 or damage > 0,
		running = (orderRuns and not recheck) or hitting,
		damage = damage,
		n = n,
		cores = cores,
		firstTake = firstTake,
	})
	local info = { damage = damage, need = Rules.TORMENTOR_DAMAGE_BAR, n = n, cores = cores }
	if quiet then
		return ok, why, info
	end
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s human-order-power ok=%s why=%s via=%s tier=%s dmg=%.0f need=%.0f n=%d cores=%d first=%s order=%s hitting=%s members=%s rank=%s",
			DotaTime(),
			Short(tickBot),
			ok == nil and "skip" or (ok and "yes" or "no"),
			why,
			tostring(via),
			tostring(tier),
			damage,
			Rules.TORMENTOR_DAMAGE_BAR,
			n,
			cores,
			firstTake and "yes" or "no",
			orderRuns and "tormentor" or "-",
			hitting and "yes" or "no",
			#names > 0 and table.concat(names, ",") or "-",
			Rules.TormentorRankText(ranked)
		)
	)
	return ok, why, info
end

-- The same read with no log line of its own, for the bots' own Tormentor question (the invite, #497: not on main yet)
-- to call before it asks. human: a living human of the team (he counts as a joiner); loc: the Tormentor's spot.
function Orders.TormentorPower(human, tickBot, loc)
	return TormentorPower(human, tickBot, loc, "invite", "ask", true)
end

-- The power read again for a running order whose bot is back after low HP or a retreat, as for a new order (#576 item:
-- live game 86ce16f, 33:24, the bots walked back toward the Tormentor from the fountain; human_orders.lua KeepTormentor
-- in #576 calls it, nil-guarded). Logs the usual human-order-power line with via=rejoin. A Tormentor order only; any
-- other kind: nil (not checked). Returns true / false / nil and its why.
function Orders.RecheckPower(order, tickBot)
	if order == nil or order.kind ~= "tormentor" then
		return nil, "kind"
	end
	return TormentorPower(order.from, tickBot, order.loc, "rejoin", order.tier, false, true)
end

-- A Roshan take dropped (mode_roshan_generic.lua: too weak at the gather, a failed commit fit): the team's "Going
-- Roshan" lines not said yet are dropped, so the human does not read "Too weak" and "Going Roshan" together (live game
-- 86ce16f, 26:03: a second ping queued "Going Roshan" in the tick the take dropped, and both were said). Logs
-- [SHy-PING] - drop id= reply=going-roshan why=<why> per line.
function Orders.DropGoingRoshan(why)
	local kept = {}
	for _, reply in ipairs(state.replies) do
		if reply.key == "going-roshan" then
			Log("- drop id=%d reply=going-roshan why=%s", reply.orderId or 0, tostring(why))
		else
			kept[#kept + 1] = reply
		end
	end
	state.replies = kept
end

-- A Roshan ping refused as too weak while a human Roshan order runs (maintainer, 2026-12-30: "yes reset running roshan
-- order"; live game 86ce16f, 26:03: the reply said "Too weak" and the bots went on): the running order ends too (done
-- why=refused-again), its unsaid "Going Roshan" lines go (Orders.DropGoingRoshan), and the take drops like the Roshan
-- mode's own drops: the team holds its Roshan calls for 30 s (roshan_window.lua NoteTeamDrop), which also ends a commit
-- unless two of ours hit Roshan already (then the power read skipped, so no too-weak refusal reaches here). A new human
-- order still goes (the Roshan mode answers it before the hold). Logs [SHy-PING] <hero> refused-again id=<running>
-- by=<the refused order> why=.
-- The same for a take that carries on after the human's order ran out (maintainer, 2026-12-30, agreed default: "a
-- too-weak refusal also drops a take that carries on after the order timed out"): no order runs then, so the take is
-- read from the Roshan mode's own marks on the bots (mode_roshan_generic.lua: _roshCarryUntil while the timeout carry
-- holds, _roshOrderCommit with _roshCommitUntil for a commit made under the order). Logs refused-again id=- by=
-- why= carry=yes who=<the carrying bots>.
local function CarryingBots()
	local now, names = DotaTime(), {}
	for _, member in ipairs(Members(true)) do
		local carry = (member._roshCarryUntil or -999) > now
		local orderCommit = member._roshOrderCommit == true and (member._roshCommitUntil or -999) > now
		if member:IsAlive() and (carry or orderCommit) then
			names[#names + 1] = Short(member)
		end
	end
	return names
end
local function EndRefusedAgain(newId, tickBot, human, why, carriers)
	local running = state.order
	if running ~= nil and running.kind == "rosh" then
		Log("%s refused-again id=%d by=%d why=%s", Short(tickBot), running.id, newId, tostring(why))
		EndOrder("refused-again")
	else
		Log(
			"%s refused-again id=- by=%d why=%s carry=yes who=%s",
			Short(tickBot),
			newId,
			tostring(why),
			table.concat(carriers or {}, ",")
		)
	end
	Orders.DropGoingRoshan("refused-again")
	local ok, err = pcall(function()
		require(GetScriptDirectory() .. "/lib/systems/roshan_window").NoteTeamDrop(
			GetTeam(),
			"refused-again",
			Short(human),
			30
		)
	end)
	if not ok then
		Log("%s refused-again-error err=%s", Short(tickBot), tostring(err))
	end
end

-- Starts an order. `found`: what Orders.ReadSpot found (target, buildings, camp), or the chat command's target.
-- `tier`: "ask" (default) / "force-near" / "force-all"; `count`: pings in a row (1 for a chat command); `acked`:
-- bots that already said their line for this ping chain (they don't say it again; order.acked starts as a copy and
-- NoteObey adds each bot that says it).
function Orders.Start(kind, via, human, loc, found, tickBot, tier, count, acked)
	tier = kind == "danger" and "ask" or (tier or "ask")
	-- A Roshan order while the bots' own Roshan question is open is the human's yes to it (#306, roshan_invite.lua): the
	-- team asked, so it goes like a forced order (the whole living team, busy bots too; maintainer, 2026-12-27: "kill
	-- window for roshan should be like tormentor. wait for human answer, and while waiting, push or farm"). The power
	-- check below still runs.
	if kind == "rosh" then
		local InviteRules = require(GetScriptDirectory() .. "/lib/systems/roshan_invite_rules")
		tier = InviteRules.AnswerTier(InviteRules.invites[GetTeam()], DotaTime(), tier)
	end
	state.nextId = state.nextId + 1
	local lane = found.lane
	local building, buildingTier = found.building, found.tier
	if kind == "push" then
		lane = lane or found.enemyLane or found.waveLane
		building, buildingTier = building or found.enemyBuilding, buildingTier or found.enemyTier
	elseif kind == "defend" then
		lane = lane or found.ourLane or found.waveLane
		building, buildingTier = building or found.ourBuilding, buildingTier or found.ourTier
	end
	local cands = Candidates(loc, lane, OrderMode({ kind = kind, lane = lane }))
	local aliveAllies = 0
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(slot)
		if member ~= nil and member:IsAlive() then
			aliveAllies = aliveAllies + 1
		end
	end
	local ourCreepsNear = false
	if kind == "push" and lane ~= nil and building ~= nil then
		local front = GetLaneFrontLocation(GetTeam(), LANE_OF[lane], 0)
		ourCreepsNear = front ~= nil and GetUnitToLocationDistance(building, front) <= 1600
	end
	local facts = {
		now = DotaTime(),
		aliveAllies = aliveAllies,
		enemiesNear = #(Fu.GetLastSeenEnemiesNearLoc(loc, 1600) or {}),
		humanNear = human ~= nil and human:IsAlive() and GetUnitToLocationDistance(human, loc) <= 2500,
		baseUnderAttack = kind ~= "defend" and BaseSiegeAwayFrom(loc),
		tier = buildingTier,
		ourCreepsNear = ourCreepsNear,
	}
	if kind == "rosh" then
		-- Refuse only while Roshan is surely dead: between 8 and 11 minutes he may be up (Rules.RoshanSurelyDead).
		facts.roshanAlive = not Rules.RoshanSurelyDead(Fu.GetRoshanKillTime(), DotaTime(), Fu.IsModeTurbo())
		if Orders.RoshBeatsPush() then
			Rules.FreePushers(cands)
		end
	end
	local need = Rules.Need(kind, facts)
	local obey, queue, ignore, decisions =
		Rules.PickResponders(kind, cands, need, { lane = lane, now = DotaTime(), tier = tier })
	facts.available = Rules.Available(decisions)
	-- Every Roshan order (asked or forced, the invite's yes too) is checked against the power of the bots that go
	-- (#306): a ping no bot goes for stays a nobody-free refusal with its busy line.
	if kind == "rosh" and facts.roshanAlive ~= false and facts.available > 0 and #obey + #queue > 0 then
		local okPower, power = pcall(RoshanPower, human, tickBot, via, tier, false, GoerSet(obey, queue))
		if okPower then
			facts.roshPower = power
		else
			Log("%s roshan-power-error err=%s", Short(tickBot), tostring(power))
		end
	elseif kind == "tormentor" and facts.available > 0 then
		-- Every Tormentor order too, against the living joiners (#306, 2026-12-27).
		local okPower, power = pcall(TormentorPower, human, tickBot, loc, via, tier)
		if okPower then
			facts.tormentorPower = power
		else
			Log("%s tormentor-power-error err=%s", Short(tickBot), tostring(power))
		end
	end
	local checkVerdict, why = Rules.Check(kind, tier, facts)
	if checkVerdict ~= "go" then
		obey, queue = {}, {}
	end
	local verdict = Rules.Verdict(checkVerdict, #obey, #queue, kind)
	if verdict == "refuse" and checkVerdict == "go" then
		why = "nobody-free"
	end
	local unitById = {}
	for _, cand in ipairs(cands) do
		unitById[cand.id] = cand.unit
	end
	local queueWhy = {}
	for _, d in ipairs(decisions) do
		if d.answer == "queue" then
			queueWhy[d.id] = d.why or "in-fight"
		end
	end
	local maxEta = 0
	if tier ~= "ask" then
		for _, id in ipairs(obey) do
			maxEta = math.max(maxEta, EtaOf(unitById[id], loc))
		end
		for _, id in ipairs(queue) do
			maxEta = math.max(maxEta, EtaOf(unitById[id], loc))
		end
	end
	local order = {
		id = state.nextId,
		kind = kind,
		via = via,
		tier = tier,
		count = count or 1,
		from = human,
		loc = loc,
		lane = lane,
		building = building,
		buildingTier = buildingTier,
		camp = found.camp,
		target = found.target,
		targetId = found.targetId,
		acked = {},
		startedAt = DotaTime(),
		untilAt = DotaTime() + Rules.OrderSeconds(kind, tier, maxEta),
		bots = {},
	}
	if order.camp ~= nil then
		order.campObj = { idx = order.camp.idx, cattr = order.camp }
	end
	for id in pairs(acked or {}) do
		order.acked[id] = true
	end
	-- A danger back-off keeps each bot's state when pinged (`was=` on its done line: ok, or busy:<mode> since #222, or
	-- chase: a fighting bot that was chasing, 2026-12-23).
	local stateById, distById = {}, {}
	if kind == "danger" then
		for _, cand in ipairs(cands) do
			local fighting = cand.state == "fight" or cand.state == "losing"
			stateById[cand.id] = (fighting and cand.chasing) and "chase" or cand.state
			distById[cand.id] = cand.dist
		end
		-- The bots near the spot that a tower defence keeps (not asked, Rules.IsDefendState): one may answer with its
		-- busy line when the ping moves nobody (DecideDangerReply, 2026-12-24).
		order.defenders = {}
		for _, d in ipairs(decisions) do
			if d.answer == "ignore" and Rules.IsDefendState(d.state) then
				order.defenders[#order.defenders + 1] = { id = d.id, dist = d.dist, state = d.state }
			end
		end
	end
	for _, id in ipairs(obey) do
		order.bots[id] = { state = "obey", unit = unitById[id], was = stateById[id], dist = distById[id] }
	end
	for _, id in ipairs(queue) do
		order.bots[id] = { state = "queue", unit = unitById[id], why = queueWhy[id] }
	end
	-- Replies (Rules.ReplyPlan): one reason only when nobody goes. A bot that goes says what it does ("Pushing bot",
	-- Rules.AckKey) at its first obey (NoteObey), not here.
	local refuser = nil
	if verdict == "refuse" and why == "nobody-free" and kind ~= "danger" then
		refuser = NearestRefuser(decisions, unitById)
	end
	local replyKey, replies = "none", {}
	local tickId = tickBot ~= nil and tickBot:GetPlayerID() or nil
	local _, ackFill = AckLine(order)
	local plan = Rules.ReplyPlan(kind, verdict, why, refuser, {
		now = DotaTime(),
		lastRefusalAt = state.refusalAt,
	})
	for _, line in ipairs(plan) do
		local speakerId = line.id or tickId
		-- A busy bot's "Pushing <lane>" names its own lane, not the order's.
		local fill = line.lane ~= nil and { lane = line.lane } or ackFill
		QueueReply(order.id, kind, speakerId, line.key, human, line.seconds, line.delay, fill)
		if replyKey == "none" then
			replyKey = line.key
		end
		replies[#replies + 1] = Short(unitById[speakerId] or MemberById(speakerId)) .. ":" .. line.key
	end
	local targetName = "-"
	if order.target ~= nil then
		targetName = Short(order.target)
	elseif building ~= nil then
		targetName = (string.gsub(building:GetUnitName(), "npc_dota_", ""))
	elseif order.camp ~= nil then
		targetName = "camp-" .. tostring(order.camp.type or "?")
	end
	local extra = ""
	if kind == "fog" then
		extra = string.format(" missing=%d", MissingEnemies())
	elseif kind == "chase" then
		extra = string.format(" seen=%.1f", found.seenAgo or -1)
	elseif kind == "danger" then
		-- wave=theirs|ours: an enemy wave within WAVE_RADIUS of the spot (it read as push / defend before 2026-12-23).
		extra = " affected=" .. NamesOf(obey) .. " wave=" .. tostring((found or {}).waveSide or "-")
	end
	Log(
		"%s order kind=%s from=%s via=%s tier=%s count=%d lane=%s target=%s verdict=%s why=%s responders=%s queued=%s reply=%s need=%s until=%.0f at=%.0f,%.0f id=%d%s replies=%s cands=%s",
		Short(tickBot),
		kind,
		Short(human),
		via,
		tier,
		order.count,
		tostring(lane or "-"),
		targetName,
		verdict,
		tostring(why),
		NamesOf(obey),
		NamesOf(queue),
		replyKey,
		tier ~= "ask" and kind ~= "farm" and "all" or tostring(need),
		order.untilAt - order.startedAt,
		loc.x,
		loc.y,
		order.id,
		extra,
		#replies > 0 and table.concat(replies, ",") or "-",
		Rules.CandsText(decisions, function(id)
			return Short(unitById[id])
		end)
	)
	-- Every bot that does not go is logged with why (the chat stays quiet: maintainer, "no reply for 'cant do'").
	for _, entry in ipairs(ignore) do
		local unit = unitById[entry.id]
		if unit ~= nil then
			Log("%s ignore id=%d kind=%s tier=%s why=%s", Short(unit), order.id, kind, tier, entry.why)
		end
	end
	for _, id in ipairs(queue) do
		Log("%s queue id=%d kind=%s tier=%s why=%s", Short(unitById[id]), order.id, kind, tier, queueWhy[id])
	end
	-- A Roshan ping refused as too weak ends a running human Roshan order too, or the take that carries on after one ran
	-- out (EndRefusedAgain).
	if kind == "rosh" and why == "too-weak-roshan" then
		if state.order ~= nil and state.order.kind == "rosh" then
			EndRefusedAgain(order.id, tickBot, human, why)
		else
			local carriers = CarryingBots()
			if #carriers > 0 then
				EndRefusedAgain(order.id, tickBot, human, why, carriers)
			end
		end
	end
	-- A danger ping runs beside the current order (only for the bots near it); a refused request leaves the current
	-- order running; an accepted one replaces it.
	if kind == "danger" then
		if #obey > 0 then
			Finish("danger", "replaced")
			state.danger = order
		else
			-- It moves nobody: a tower defender near the spot may say its busy line now (DecideDangerReply).
			DecideDangerReply(order, true)
		end
	elseif verdict ~= "refuse" then
		EndOrder("replaced")
		state.order = order
	end
	return order, verdict, why
end

-- Chat commands, from the reply member's chat callback (ability_item_usage_generic.lua Usage.SetReplyHumanTime).
-- Returns true when the text was an order command (no other chat reply then).
function Orders.OnChat(chatEvent)
	if chatEvent == nil then
		return false
	end
	-- `!wardrec` (#523): an ally human toggles ward spot recording; the reply member answers on its next think.
	if WardRecord.IsCommand(chatEvent.string) then
		local senderId = chatEvent.player_id
		if senderId ~= nil and not IsPlayerBot(senderId) and Fu.Role.IsAllyMemberID(senderId) then
			QueueText(Fu.Role.GetReplyMemberID(), WardRecord.Toggle(senderId))
		end
		return true
	end
	-- While recording, an ally human's chat line (team or all chat) is a note on the last spot (#523).
	if WardRecord.IsOn() then
		local senderId = chatEvent.player_id
		if senderId ~= nil and not IsPlayerBot(senderId) and Fu.Role.IsAllyMemberID(senderId) then
			WardRecord.Note(senderId, chatEvent.string, chatEvent.team_only)
		end
	end
	local command = Rules.ParseChat(chatEvent.string)
	if command == nil then
		return false
	end
	local senderId = chatEvent.player_id
	if senderId == nil or IsPlayerBot(senderId) or not Fu.Role.IsAllyMemberID(senderId) then
		return true
	end
	state.chat = {
		kind = command.kind,
		lane = command.lane,
		all = command.all,
		cmd = command.cmd,
		senderId = senderId,
		at = GameTime(),
	}
	return true
end

-- The furthest-forward building of `team` on `lane` (tier 1 first): building, tier.
local function FrontTower(team, laneName)
	for tier, towerId in ipairs(TOWERS[laneName]) do
		local tower = GetTower(team, towerId)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			return tower, tier
		end
	end
	return nil, 4
end

local function StartChatOrder(chat, tickBot)
	local human = MemberById(chat.senderId)
	if chat.kind == "stop" then
		local hadOrder = state.order ~= nil or state.danger ~= nil
		EndOrder("cancelled")
		Finish("danger", "cancelled")
		Log("%s order kind=stop from=%s via=chat verdict=%s", Short(tickBot), Short(human), hadOrder and "go" or "none")
		if hadOrder then
			QueueReply(nil, "stop", tickBot:GetPlayerID(), "cancelled", human)
		end
		return
	end
	if (chat.kind == "push" or chat.kind == "defend") and chat.lane == nil then
		Log("%s order kind=%s from=%s via=chat verdict=refuse why=no-lane", Short(tickBot), chat.kind, Short(human))
		-- Names the command that was typed (game 080, maintainer: "sending !def asked confirm 'which lane? !push
		-- top/mid/bot'").
		QueueReply(nil, chat.kind, tickBot:GetPlayerID(), "which_lane", human, nil, nil, { cmd = chat.cmd })
		return
	end
	local found = {}
	local loc = nil
	if chat.kind == "push" then
		local tower, tier = FrontTower(GetOpposingTeam(), chat.lane)
		found.lane, found.building, found.tier = chat.lane, tower, tier
		loc = tower ~= nil and tower:GetLocation() or GetLaneFrontLocation(GetTeam(), LANE_OF[chat.lane], 0)
	elseif chat.kind == "defend" then
		local tower, tier = FrontTower(GetTeam(), chat.lane)
		found.lane, found.building, found.tier = chat.lane, tower, tier
		loc = tower ~= nil and tower:GetLocation() or GetLaneFrontLocation(GetTeam(), LANE_OF[chat.lane], 0)
	elseif chat.kind == "rosh" then
		loc = Fu.GetCurrentRoshanLocation()
	elseif chat.kind == "group" and human ~= nil then
		loc = human:GetLocation()
	end
	if loc == nil then
		return
	end
	-- A chat command is FORCE NEAR; with "all" (`!push top all`) FORCE ALL (maintainer, 2026-11-23).
	Orders.Start(chat.kind, "chat", human, loc, found, tickBot, chat.all and "force-all" or "force-near", 1)
end

-- A hero order's target: his spot while we see him alive (order.targetLoc); once he is dead the order ends (done
-- why=target-dead) and his last spot and the time go into state.targetDeath, so a ping on the body right after is
-- dropped (SkipTargetDeathSpot). Run by the order tick and before a new ping is read: the ping is read on every
-- think, the tick only every TICK_SECONDS, so a click right after the death could come first. Returns true when the
-- order ended.
local function EndIfTargetDead()
	local order = state.order
	if order == nil or not TARGET_KINDS[order.kind] or order.targetId == nil then
		return false
	end
	if IsHeroAlive(order.targetId) then
		local target = order.target
		if Fu.IsValidHero(target) and target:CanBeSeen() and target:GetPlayerID() == order.targetId then
			local loc = target:GetLocation()
			order.targetLoc = { x = loc.x, y = loc.y }
		end
		return false
	end
	-- His last spot: where we last saw him on this order, else the game's last-seen spot, else the order's own spot.
	local spot, src = order.targetLoc, "seen"
	if spot == nil then
		local okInfo, info = pcall(GetHeroLastSeenInfo, order.targetId)
		local last = okInfo and type(info) == "table" and info[1] or nil
		if last ~= nil and last.location ~= nil then
			spot, src = last.location, "last-seen"
		else
			spot, src = order.loc, "order"
		end
	end
	if spot ~= nil then
		local ok, unitName = pcall(GetSelectedHeroName, order.targetId)
		local name = Short(order.target)
		if ok and type(unitName) == "string" and unitName ~= "" then
			name = string.gsub(unitName, "npc_dota_hero_", "")
		end
		state.targetDeath = { x = spot.x, y = spot.y, at = GameTime(), name = name, src = src, orderId = order.id }
	end
	EndOrder("target-dead")
	return true
end

-- A ping on the spot where the hero order's target just died is the human still clicking on him (live game 36f2112,
-- 48:36), not a new order: dropped (Rules.OnTargetDeathSpot), unless a living enemy hero is on the spot. Returns true
-- when it is dropped.
local function SkipTargetDeathSpot(bot, ping)
	EndIfTargetDead()
	local death = state.targetDeath
	if death == nil then
		return false
	end
	local loc = ping.location
	local skip, dist, age = Rules.OnTargetDeathSpot(
		death,
		{ x = loc.x, y = loc.y, time = ping.time },
		VisibleEnemyHero(loc, Rules.HERO_RADIUS) ~= nil
	)
	if not skip then
		return false
	end
	Log(
		"%s skip why=target-dead-spot target=%s age=%.1f dist=%.0f at=%.0f,%.0f spot=%s id=%d",
		Short(bot),
		tostring(death.name),
		age,
		dist,
		loc.x,
		loc.y,
		death.src,
		death.orderId or -1
	)
	return true
end
Orders.SkipTargetDeathSpot = SkipTargetDeathSpot

local function StartPingOrder(human, ping, tickBot)
	local loc = ping.location
	local facts, found = Orders.ReadSpot(loc, ping.normal_ping)
	local kind = Rules.Classify(facts)
	local targetKey = nil
	if found.target ~= nil then
		targetKey = "hero" .. tostring(found.targetId)
	elseif found.enemyBuilding ~= nil or found.ourBuilding ~= nil then
		targetKey = (found.enemyBuilding or found.ourBuilding):GetUnitName()
	end
	local lane = nil
	if kind == "push" then
		lane = found.enemyLane or found.waveLane
	elseif kind == "defend" then
		lane = found.ourLane or found.waveLane
	end
	local current = {
		time = ping.time,
		x = loc.x,
		y = loc.y,
		targetKey = targetKey,
		humanId = human:GetPlayerID(),
		normal = ping.normal_ping,
		kind = kind,
		lane = lane,
	}
	-- Pings in a row on the same spot, target or (push / defend) lane, each within 3s of the one before: 1 ask, 2
	-- force near, 3+ force all (Rules.IsInsist).
	local prev = state.prevPing
	local same = prev ~= nil and prev.humanId == current.humanId
	current.count = same and Rules.PingCount(prev, current) or 1
	if same and current.count == 1 then
		-- A quick ping that did not chain (game 077: pings 590-620 apart around one tower never reached count=3).
		local age = current.time - prev.time
		local now = GameTime()
		if age > 0 and age <= Rules.INSIST_SECONDS + 1 and now >= (state.insistMissLogAt or -999) + 1 then
			state.insistMissLogAt = now
			local dx, dy = current.x - prev.x, current.y - prev.y
			Log(
				"%s insist-miss dist=%.0f age=%.1f kind=%s lane=%s prev=%s/%s normal=%s/%s",
				Short(human),
				math.sqrt(dx * dx + dy * dy),
				age,
				kind,
				tostring(lane or "-"),
				tostring(prev.kind or "-"),
				tostring(prev.lane or "-"),
				tostring(prev.normal),
				tostring(current.normal)
			)
		end
	end
	local tier = kind == "danger" and "ask" or Rules.Tier(current.count)
	local acked = nil
	if current.count >= 2 then
		-- The order is forced now: a reason not said yet is dropped, and the bots that already said their line for
		-- this chain don't say it again. A danger ping is never forced, so it drops nothing (a defender's busy line
		-- stays the chain's one reply).
		if kind ~= "danger" then
			DropRefusals()
		end
		acked = prev.acked
	end
	local via = current.count >= 2 and "insist" or "ping"
	local order, verdict = Orders.Start(kind, via, human, loc, found, tickBot, tier, current.count, acked)
	-- The chain's acked bots: the running order's own table when this ping made one (NoteObey adds the bots that say
	-- their line later; a danger ping's one reply, DecideDangerReply, too), else the ones from before.
	if verdict ~= "refuse" then
		current.acked = order.acked
	else
		current.acked = {}
		for id in pairs(acked or {}) do
			current.acked[id] = true
		end
	end
	state.prevPing = current
end

-- Keeps the current order up to date: ends it when it is done, lets queued bots go after their fight.
local function KeepOrder()
	local now = DotaTime()
	WatchDanger(now)
	-- The danger ping's one reply, once the bots that back off have moved (or at the timeout).
	if state.danger ~= nil then
		DecideDangerReply(state.danger, now > state.danger.untilAt)
	end
	if state.danger ~= nil and now > state.danger.untilAt then
		Finish("danger", "timeout")
	end
	local order = state.order
	if order == nil then
		return
	end
	if now > order.untilAt then
		return EndOrder("timeout")
	end
	if EndIfTargetDead() then
		return
	end
	if order.kind == "push" and order.building ~= nil and (order.building:IsNull() or not order.building:IsAlive()) then
		return EndOrder("building-dead")
	end
	if order.kind == "rosh" and Rules.RoshanSurelyDead(Fu.GetRoshanKillTime(), DotaTime(), Fu.IsModeTurbo()) then
		return EndOrder("roshan-dead")
	end
	if order.kind == "defend" and now - order.startedAt > 8 then
		local enemies = #(Fu.GetLastSeenEnemiesNearLoc(order.loc, 1600) or {})
		local creeps = 0
		for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
			if Fu.IsValid(creep) and IsLaneCreep(creep) and GetUnitToLocationDistance(creep, order.loc) <= 1200 then
				creeps = creeps + 1
			end
		end
		if enemies == 0 and creeps == 0 then
			return EndOrder("defence-over")
		end
	end
	if order.kind == "farm" and order.camp ~= nil and IsLocationVisible(order.camp.location) then
		local near = false
		for _, entry in pairs(order.bots) do
			if
				entry.state == "obey"
				and entry.unit:IsAlive()
				and GetUnitToLocationDistance(entry.unit, order.camp.location) <= 800
			then
				near = true
			end
		end
		if near then
			local creepsLeft = 0
			for _, creep in pairs(GetUnitList(UNIT_LIST_NEUTRAL_CREEPS) or {}) do
				if Fu.IsValid(creep) and GetUnitToLocationDistance(creep, order.camp.location) <= 700 then
					creepsLeft = creepsLeft + 1
				end
			end
			if creepsLeft == 0 then
				return EndOrder("cleared")
			end
		end
	end
	if order.kind == "fog" or order.kind == "chase" then
		local enemy = VisibleEnemyHero(order.loc, 900, order.kind == "chase" and order.targetId or nil)
		if enemy ~= nil and enemy ~= order.target then
			order.target, order.targetId = enemy, enemy:GetPlayerID()
			Log("%s retarget id=%d kind=%s target=%s", Short(enemy), order.id, order.kind, Short(enemy))
		end
	end
	-- Queued bots join when they can, and say their line at their first obey (NoteObey; maintainer: "on my way" only
	-- when acknowledging).
	-- A request's queued bot (in a fight) leaves when it dies or retreats; a forced order's queued bot (dead,
	-- channelling, very low) waits until it respawns, the channel ends or it is healed (Rules.ForceRejoin).
	for _, entry in pairs(order.bots) do
		if entry.state == "queue" then
			local join = false
			if order.tier ~= "ask" and entry.why ~= "in-fight" then
				join = Rules.ForceRejoin(entry.why, ForceFacts(entry.unit))
			else
				local botState = BotState(entry.unit)
				if botState == "ok" then
					join = true
				elseif botState == "dead" or botState == "retreat" or botState == "low-hp" then
					LeaveOrder(order, entry, botState)
					if state.order ~= order then
						return
					end
				end
			end
			if join then
				entry.state, entry.logged, entry.after = "obey", false, entry.why or "in-fight"
			end
		end
	end
end

-- Our fountain building ("dota_fountain" in the allied building list, as the game 070 unit survey showed), looked up
-- at most every 5s until found, then kept; nil until then (the spawn point alone counts). Not hard-coded: the spawn
-- point Fu.GetTeamFountain() is ~1040 from it.
local function OwnFountainBuilding()
	if state.fountainBuilding ~= nil then
		return state.fountainBuilding
	end
	local now = GameTime()
	if state.fountainLookAt ~= nil and now - state.fountainLookAt < 5 and now >= state.fountainLookAt then
		return nil
	end
	state.fountainLookAt = now
	-- The one nearest our spawn point, within 3000 of it (the survey listed only our own fountain; this keeps an
	-- enemy one out should the list ever hold it).
	local spawn = Fu.GetTeamFountain()
	local best, bestDist = nil, 3000
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
		if unit ~= nil and not unit:IsNull() and unit:GetUnitName() == "dota_fountain" then
			local loc = unit:GetLocation()
			local dist = spawn ~= nil and Dist(loc, spawn) or 0
			if dist <= bestDist then
				best, bestDist = loc, dist
			end
		end
	end
	if best ~= nil then
		state.fountainBuilding = best
		Log(
			"%s fountain-building at=%.0f,%.0f from-spawn=%.0f",
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			best.x,
			best.y,
			bestDist
		)
	end
	return best
end

-- Run by every bot from mode_assemble_generic.lua's GetDesire; the team's work happens at most every TICK_SECONDS.
function Orders.Tick(bot)
	if bot == nil or not bot:IsBot() or GetGameState() ~= GAME_STATE_GAME_IN_PROGRESS then
		return
	end
	SayPendingReply(bot)
	local now = GameTime()
	-- The ping is read on every bot's think, before the tick gate: only the newest ping is visible, so a fast burst
	-- (3 clicks within 0.4s) read every TICK_SECONDS would count as 2. It only does work when a new ping arrives.
	local human, ping = Orders.NewestHumanPing()
	if
		human ~= nil
		and ping ~= nil
		and ping.location ~= nil
		and ping.time ~= state.lastPingTime
		and now - ping.time <= PING_FRESH_SECONDS
	then
		state.lastPingTime = ping.time
		-- A ping in our own fountain area is never an order (maintainer 2026-11-23: five pings there are the
		-- credit line in ping_streak.lua, #217); without this, 3+ quick pings there forced the team home. Measured
		-- from the spawn point and from the fountain building (game 077: a ping on the building was not skipped).
		local inFountain, near = Rules.InOwnFountainArea(ping.location, Fu.GetTeamFountain(), OwnFountainBuilding())
		if WardRecord.IsOn() then
			-- While `!wardrec` is on (#523) a ping is a ward spot, never an order.
			local reply = WardRecord.Record(bot, human, ping)
			pcall(
				print,
				string.format(
					"[SHy-PING] t=%.0f %s skip why=wardrec at=%.0f,%.0f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					ping.location.x,
					ping.location.y
				)
			)
			if reply ~= nil then
				QueueText(bot:GetPlayerID(), reply)
			end
		elseif inFountain then
			pcall(
				print,
				string.format(
					"[SHy-PING] t=%.0f %s skip why=own-fountain near=%s at=%.0f,%.0f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(near),
					ping.location.x,
					ping.location.y
				)
			)
		elseif not SkipTargetDeathSpot(bot, ping) then
			StartPingOrder(human, ping, bot)
		end
	end
	if now - state.tickAt < TICK_SECONDS and now >= state.tickAt then
		return
	end
	state.tickAt = now
	if state.chat ~= nil then
		local chat = state.chat
		state.chat = nil
		StartChatOrder(chat, bot)
	end
	KeepOrder()
end

-- This bot's part in the current order: the order and its entry while the bot obeys it, else nil. A bot leaves the
-- order when it dies, retreats or drops under LEAVE_HP. The first call under an order prints its obey line.
local function EntryOf(order, bot)
	if order == nil or bot == nil then
		return nil
	end
	local entry = order.bots[bot:GetPlayerID()]
	if entry == nil or entry.state ~= "obey" or entry.unit ~= bot then
		return nil
	end
	return entry
end

-- This bot's part in a danger ping's back-off (Rules.DANGER_RADIUS around it when pinged), else nil. It ends when
-- the bot is DANGER_SAFE away, dies, retreats (the retreat mode moves it away anyway) or defends a tower.
local function DangerFor(bot)
	local order = state.danger
	local entry = EntryOf(order, bot)
	if entry == nil then
		return nil
	end
	if not bot:IsAlive() then
		LeaveOrder(order, entry, "dead")
		return nil
	end
	if Fu.IsRetreating(bot) then
		LeaveOrder(order, entry, "retreat")
		return nil
	end
	-- A tower defence that took the bot during its back-off keeps it (maintainer decision, 2026-12-23: "X-ping do not
	-- take off defend"; a bot already defending when pinged is not asked, Rules.IsDefendState).
	if Fu.IsDefending(bot) then
		-- Taken before it moved: it may answer the ping with its busy line, as a defender that was not asked
		-- (DecideDangerReply).
		if not entry.moved then
			entry.defendState = "busy:" .. tostring(BUSY_MODE_NAMES[bot:GetActiveMode()] or "defend")
		end
		LeaveOrder(order, entry, "defend")
		return nil
	end
	if GetUnitToLocationDistance(bot, order.loc) >= Rules.DANGER_SAFE then
		LeaveOrder(order, entry, "safe")
		return nil
	end
	return order, entry
end

-- This bot's part in the current order: the order and its entry, else nil. While the bot backs off from a danger
-- ping (DangerFor) the order waits (the back-off, DangerBackoff, is at least a forced order's 0.97).
function Orders.ForBot(bot)
	local order = state.order
	local entry = EntryOf(order, bot)
	if entry == nil or DangerFor(bot) ~= nil then
		return nil
	end
	-- A forced bot that dies or drops under FORCE_MIN_HP queues again and rejoins when it is back (KeepOrder); a
	-- retreat does not end its part (its own desire decides which mode runs meanwhile).
	if order.tier ~= "ask" then
		local why = nil
		if not bot:IsAlive() then
			why = "dead"
		elseif Fu.GetHP(bot) < Rules.FORCE_MIN_HP then
			why = "low-hp"
		end
		if why ~= nil then
			entry.state, entry.why = "queue", why
			Log("%s queue id=%d kind=%s tier=%s why=%s", Short(bot), order.id, order.kind, order.tier, why)
			return nil
		end
		return order, entry
	end
	if not bot:IsAlive() then
		LeaveOrder(order, entry, "dead")
		return nil
	end
	if Fu.GetHP(bot) < Orders.LEAVE_HP then
		LeaveOrder(order, entry, "low-hp")
		return nil
	end
	if Fu.IsRetreating(bot) then
		LeaveOrder(order, entry, "retreat")
		return nil
	end
	return order, entry
end

-- The bot's first obey of an order (it is in the order's mode now): logs it, and the bot says what it does then, once
-- per ping chain (Rules.ShouldAck; game 078: a bot picked for a camp said "Clearing the camp" and never went).
local function NoteObey(bot, order, entry)
	if entry.logged then
		return
	end
	entry.logged = true
	local id = bot:GetPlayerID()
	-- A danger back-off: the bot moved, so it may be the one that answers the ping (DecideDangerReply).
	if order.kind == "danger" then
		entry.moved = true
		order.firstMoveAt = order.firstMoveAt or DotaTime()
	end
	local ack = order.acked ~= nil and Rules.ShouldAck(order.kind, order.acked, id)
	if ack then
		order.acked[id] = true
		local ackKey, ackFill = AckLine(order)
		QueueReply(order.id, order.kind, id, ackKey, order.from, nil, nil, ackFill)
	end
	Log(
		"%s obey id=%d kind=%s via=%s tier=%s mode=%d dist=%.0f ack=%s%s",
		Short(bot),
		order.id,
		order.kind,
		order.via,
		tostring(order.tier),
		bot:GetActiveMode(),
		GetUnitToLocationDistance(bot, order.loc),
		ack and "yes" or "no",
		entry.after ~= nil and (" after=" .. (entry.after == "in-fight" and "fight" or entry.after)) or ""
	)
end

-- The bot's retreat desire from its last think (mode_retreat_generic.lua publishes it), or nil when older than 1s.
local function RetreatDesireNow(bot)
	local last = bot._retreatFinalDesire
	if last == nil or last.d == nil or DotaTime() - (last.t or -999) > 1 then
		return nil
	end
	return last.d
end

-- Seconds between two yield lines of one bot while the same dodge goes on.
local YIELD_LOG_SECONDS = 3

-- `desire` cut under a running dodge (Rules.YieldToDodge; #225: a forced order at 0.97 could take the bot back from
-- Valve's evasive maneuvers at 0.90-0.96). Logs the yield when it starts and every YIELD_LOG_SECONDS, and the resume.
local function YieldToDodge(bot, order, desire)
	local evasive = nil
	if bot:GetActiveMode() == BOT_MODE_EVASIVE_MANEUVERS then
		evasive = bot:GetActiveModeDesire()
	end
	local cut, yielded = Rules.YieldToDodge(desire, evasive)
	local now = DotaTime()
	local id = order ~= nil and order.id or -1
	if yielded then
		if bot._orderYieldSince == nil or bot._orderYieldId ~= id then
			bot._orderYieldSince, bot._orderYieldId, bot._orderYieldLogAt = now, id, nil
		end
		if now >= (bot._orderYieldLogAt or -999) then
			bot._orderYieldLogAt = now + YIELD_LOG_SECONDS
			Log(
				"%s yield id=%d to=evasive des=%.2f evasive=%.2f order=%.2f tier=%s",
				Short(bot),
				id,
				cut,
				evasive,
				desire,
				order ~= nil and tostring(order.tier) or "danger"
			)
		end
	elseif bot._orderYieldSince ~= nil and evasive == nil then
		-- Only for the order it yielded (a later order's first think does not print the old one's resume).
		if bot._orderYieldId == id then
			Log("%s resume id=%d after=evasive held=%.1f des=%.2f", Short(bot), id, now - bot._orderYieldSince, desire)
		end
		bot._orderYieldSince, bot._orderYieldId, bot._orderYieldLogAt = nil, nil, nil
	end
	return cut
end

-- Seconds between two order-yield lines of one bot while it stays outnumbered.
local ON_WAY_LOG_SECONDS = 3

-- Does the on-way back-off take this bot (Rules.OnWayBackWanted: not in our own base)?
local function OnWayBackWanted(bot)
	local ancient = GetAncient(GetTeam())
	return Rules.OnWayBackWanted(ancient ~= nil and GetUnitToUnitDistance(bot, ancient) or nil)
end

-- Is this bot's forced order giving way on the way, outnumbered (#306, Rules.OutnumberedOnWay with the hold of
-- Rules.OnWayYield)? Then the order lets go of the bot and the on-way back-off (OnWayBackDesire / OnWayBackThink, in
-- the assemble mode) walks it out, until it has left: ON_WAY_BACK_DIST from where it last counted outnumbered
-- (entry.onWayAnchor). Counted once per frame per bot (BaseDesire runs for every push, defend and Roshan hook). The
-- enemy heroes are the last-seen ones (one per player, so illusions do not count; seen in the last 5 s), ours are every
-- living team member, humans included. Logs:
-- [SHy-PING] t= <hero> order-yield why=outnumbered-on-way id= kind= tier= enemies= allies= dist= retreat= order= back=
-- (at the start, then every 3 s; back=: the back-off's desire, or home: none in our base) and
-- <hero> order-resume id= kind= why=arrived|left held= dist= moved= (moved=: from the anchor).
local function OnWayYield(bot, order)
	if order == nil or order.tier == "ask" or not Rules.ON_WAY_KINDS[order.kind or ""] or order.loc == nil then
		return false
	end
	local entry = order.bots[bot:GetPlayerID()]
	if entry == nil then
		return false
	end
	local frame = GameTime()
	if entry.onWayFrame == frame then
		return entry.onWayYield == true
	end
	entry.onWayFrame = frame
	local now = DotaTime()
	local here = bot:GetLocation()
	local dist = GetUnitToLocationDistance(bot, order.loc)
	local arrived = dist <= Rules.ON_WAY_ARRIVE
	local enemies, allies = 0, 1
	if not arrived then
		enemies = #(Fu.GetLastSeenEnemiesNearLoc(here, Rules.ON_WAY_RADIUS) or {})
		if enemies >= 2 then
			allies = #(Fu.GetAlliesNearLoc(here, Rules.ON_WAY_RADIUS) or {})
		end
	end
	local outnumbered = Rules.OutnumberedOnWay(order.kind, order.tier, dist, enemies, allies)
	if outnumbered then
		entry.onWayAnchor = here
	end
	local movedBack = entry.onWayAnchor ~= nil and Dist(here, entry.onWayAnchor) or 0
	local was = entry.onWayYield == true
	local yield, heldUntil = Rules.OnWayYield(outnumbered, entry.onWayUntil, now, arrived, movedBack)
	entry.onWayYield, entry.onWayUntil = yield, heldUntil
	if yield then
		if not was then
			entry.onWaySince = now
		end
		if outnumbered and (not was or now >= (entry.onWayLogAt or -999)) then
			entry.onWayLogAt = now + ON_WAY_LOG_SECONDS
			local retreat = RetreatDesireNow(bot)
			Log(
				"%s order-yield why=outnumbered-on-way id=%d kind=%s tier=%s enemies=%d allies=%d dist=%.0f retreat=%s order=%.2f back=%s",
				Short(bot),
				order.id,
				order.kind,
				tostring(order.tier),
				enemies,
				allies,
				dist,
				retreat ~= nil and string.format("%.2f", retreat) or "-",
				Rules.OrderDesire(order.tier, Fu.GetHP(bot), retreat, true),
				OnWayBackWanted(bot) and string.format("%.2f", Rules.OnWayBackDesire(retreat, entry.onWayOutbid))
					or "home"
			)
		end
	elseif was then
		Log(
			"%s order-resume id=%d kind=%s why=%s held=%.1f dist=%.0f moved=%.0f",
			Short(bot),
			order.id,
			order.kind,
			arrived and "arrived" or "left",
			now - (entry.onWaySince or now),
			dist,
			movedBack
		)
		entry.onWayAnchor, entry.onWayOutbid, entry.onWayOutbidMode, entry.onWayBackLogAt = nil, nil, nil, nil
	end
	return yield
end

-- The on-way back-off (#306): while this bot's forced order gives way (OnWayYield) out of our base (OnWayBackWanted),
-- the assemble mode takes it at Rules.OnWayBackDesire (outbidding the mode seen holding it, Rules.DangerLatch, kept on
-- the entry for this yield), under a strong retreat and a dodge.
local function OnWayBackDesire(bot, order, entry)
	local mode = bot:GetActiveMode()
	local name = mode == BOT_MODE_ATTACK and "attack" or BUSY_MODE_NAMES[mode]
	if name ~= nil and mode ~= BOT_MODE_ASSEMBLE then
		entry.onWayOutbid = Rules.DangerLatch(entry.onWayOutbid, name, bot:GetActiveModeDesire())
		entry.onWayOutbidMode = name
	end
	return YieldToDodge(bot, order, Rules.OnWayBackDesire(RetreatDesireNow(bot), entry.onWayOutbid))
end

-- The back-off's step (Rules.OnWayBackStep): away from the last-seen enemy heroes within ON_WAY_RADIUS, toward our
-- fountain. Logs at the start of a yield's walk and every ON_WAY_LOG_SECONDS: [SHy-PING] <hero> order-back id= kind=
-- enemies= dist= moved=<from the anchor> from=<the mode it was pulled out of> to=x,y.
local function OnWayBackThink(bot, order, entry)
	local here = bot:GetLocation()
	local sumX, sumY, n = 0, 0, 0
	for _, playerId in ipairs(Fu.GetLastSeenEnemiesNearLoc(here, Rules.ON_WAY_RADIUS) or {}) do
		local info = GetHeroLastSeenInfo(playerId)
		local seen = info ~= nil and info[1] or nil
		if seen ~= nil and seen.location ~= nil then
			sumX, sumY, n = sumX + seen.location.x, sumY + seen.location.y, n + 1
		end
	end
	local home = Fu.GetTeamFountain()
	local x, y =
		Rules.OnWayBackStep(here.x, here.y, n > 0 and sumX / n or nil, n > 0 and sumY / n or nil, home.x, home.y)
	local to = Vector(x, y, here.z or 0)
	if not IsLocationPassable(to) then
		to = Fu.AdjustLocationWithOffsetTowardsFountain(here, Rules.ON_WAY_STEP)
	end
	local now = DotaTime()
	if now >= (entry.onWayBackLogAt or -999) then
		entry.onWayBackLogAt = now + ON_WAY_LOG_SECONDS
		Log(
			"%s order-back id=%d kind=%s enemies=%d dist=%.0f moved=%.0f from=%s to=%.0f,%.0f",
			Short(bot),
			order.id,
			order.kind,
			n,
			GetUnitToLocationDistance(bot, order.loc),
			entry.onWayAnchor ~= nil and Dist(here, entry.onWayAnchor) or 0,
			tostring(entry.onWayOutbidMode or "-"),
			to.x,
			to.y
		)
	end
	bot:Action_MoveToLocation(to)
end

-- The order's desire for this bot before a dodge (Rules.OrderDesire): a request 0.75, a forced order 0.97, fading
-- with HP and kept under a strong retreat, and 0 while it gives way on the way (OnWayYield; the back-off,
-- OnWayBackThink, walks it out). A danger back-off: Rules.DangerDesire.
local function BaseDesire(bot, order)
	return Rules.OrderDesire(
		order ~= nil and order.tier or "ask",
		Fu.GetHP(bot),
		RetreatDesireNow(bot),
		OnWayYield(bot, order)
	)
end

-- The order's desire for this bot: BaseDesire, under a running dodge (YieldToDodge).
local function Desire(bot, order)
	return YieldToDodge(bot, order, BaseDesire(bot, order))
end

-- Modes the back-off logs pulling a bot out of (danger-yield); the assemble mode is the back-off itself, and a retreat
-- or a dodge ends or pauses it (DangerFor, YieldToDodge).
local DANGER_SKIP_LOG = { assemble = true }

-- The danger back-off's desire for this bot: Rules.DangerDesire, outbidding a chase, farm or Roshan mode that held the
-- bot above 0.97 (Rules.DangerLatch, kept on the entry for this ping: maintainer decision 2026-12-23, "X ping interrupt
-- chase, farming, and roshan even already fight"). Logs, once per mode the bot is pulled out of:
-- [SHy-PING] <hero> danger-yield id= mode=<name> des=<that mode's desire> backoff=<the back-off's> was=<state pinged>.
local function DangerBackoff(bot, order, entry)
	local mode = bot:GetActiveMode()
	local name = mode == BOT_MODE_ATTACK and "attack" or BUSY_MODE_NAMES[mode]
	local retreatDesire = RetreatDesireNow(bot)
	if name ~= nil and not DANGER_SKIP_LOG[name] then
		local modeDesire = bot:GetActiveModeDesire()
		entry.outbid = Rules.DangerLatch(entry.outbid, name, modeDesire)
		if entry.outbidMode ~= name then
			entry.outbidMode = name
			Log(
				"%s danger-yield id=%d mode=%s des=%.2f backoff=%.2f was=%s",
				Short(bot),
				order.id,
				name,
				modeDesire or -1,
				Rules.DangerDesire(retreatDesire, entry.outbid),
				tostring(entry.was or "-")
			)
		end
	end
	return Rules.DangerDesire(retreatDesire, entry.outbid)
end

-- Push.GetPushDesire for a lane the bot is not ordered to: the most that lane may return while the bot carries out a
-- forced order (just under the order's desire, so a kill push at 0.99 does not pull it away; maintainer, game 078:
-- the human insisting outranks the team's calls), else nil.
-- While the bot backs off from a danger ping (#222), every lane stays under the back-off.
function Orders.CapForOrder(bot)
	local danger, dangerEntry = DangerFor(bot)
	if danger ~= nil then
		return DangerBackoff(bot, danger, dangerEntry) - 0.01
	end
	local order = Orders.ForBot(bot)
	if order == nil or order.tier == "ask" or order.kind == "danger" then
		return nil
	end
	return Desire(bot, order) - 0.01
end

-- A human's Roshan call goes before any push now: their base is open and we are more (StrengthPush.BaseCloseOut; the
-- whole team follows it then, maintainer 2026-12-25). strength_push.lua loads this module on first use, so this side
-- does the same.
function Orders.RoshBeatsPush()
	if Orders.strengthPush == nil then
		local ok, module = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
		Orders.strengthPush = ok and type(module) == "table" and module or false
	end
	return Orders.strengthPush ~= false and Orders.strengthPush.BaseCloseOut() == true
end

-- Push.GetPushDesire: the most a lane the bot is not ordered to may return, else nil. CapForOrder for a forced order;
-- and for a Roshan ping the team agreed with, just under its 0.75 while Orders.RoshBeatsPush. Game 252: the ping of
-- t=2883 waited for the fight to end, and from t=2895 two bots read `call desire=0.75 why=ping` against
-- `advantage-push desire=0.90`: nobody went until a forced ping at t=2907. Line, once per order and bot, with the
-- `desire` it holds down: [SHy-PING] <hero> push-cap id= why=rosh-call from= to=.
function Orders.PushCap(bot, desire)
	local cap = Orders.CapForOrder(bot)
	if cap ~= nil then
		return cap
	end
	local order = Orders.ForBot(bot)
	if order == nil or order.kind ~= "rosh" or not Orders.RoshBeatsPush() then
		return nil
	end
	cap = Desire(bot, order) - 0.01
	if (desire or 0) > cap and bot._roshPushCapId ~= order.id then
		bot._roshPushCapId = order.id
		Log("%s push-cap id=%d why=rosh-call from=%.2f to=%.2f", Short(bot), order.id or -1, desire, cap)
	end
	return cap
end

-- Push.GetPushDesire: the order's desire for the ordered lane, else nil.
function Orders.PushDesire(bot, lane)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.kind ~= "push" or LANE_OF[order.lane] ~= lane then
		return nil
	end
	if bot:GetActiveMode() == PUSH_MODE[lane] then
		NoteObey(bot, order, entry)
	end
	return Desire(bot, order)
end

-- Defend.GetDefendDesire: the order's desire for the ordered lane, else nil.
function Orders.DefendDesire(bot, lane)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.kind ~= "defend" or LANE_OF[order.lane] ~= lane then
		return nil
	end
	if bot:GetActiveMode() == DEFEND_MODE[lane] then
		NoteObey(bot, order, entry)
	end
	return Desire(bot, order)
end

-- mode_roshan_generic.lua: while this bot is called to Roshan, "ping" (a single Roshan ping the team agreed with:
-- the pit safety checks still apply) or "order" (a forced call: a repeated ping or `!rosh`: go anyway), and the
-- order's desire (Rules.OrderDesire); else false.
-- Roshan may be up (not killed in the last 8 minutes; turbo 4): a human's Roshan call is followed then, even before
-- Fu.IsRoshanAlive's 11-minute mark (game 082, 24:05).
function Orders.RoshanMaybeUp()
	return not Rules.RoshanSurelyDead(Fu.GetRoshanKillTime(), DotaTime(), Fu.IsModeTurbo())
end
function Orders.RoshCalled(bot)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.kind ~= "rosh" then
		return false
	end
	if bot:GetActiveMode() == BOT_MODE_ROSHAN then
		NoteObey(bot, order, entry)
	end
	return order.tier == "ask" and "ping" or "order", Desire(bot, order)
end

-- The team's Roshan order, whichever bots it holds: "ping" (a Roshan ping the team agreed with), "order" (a forced
-- call), else false. mode_roshan_generic.lua counts the human in the take with this, so every bot agrees on it
-- (cursor review fix A.4: Orders.RoshCalled is nil for a bot that did not obey the order or is backing off a danger
-- ping, so the bots disagreed whether the human counts). No NoteObey: it reads only.
function Orders.TeamRoshCall()
	local order = state.order
	if order == nil or order.kind ~= "rosh" then
		return false
	end
	-- The order's human is on our team (the module state is the team's own; this guards it anyway).
	local ok, team = pcall(function()
		return order.from:GetTeam()
	end)
	if ok and team ~= nil and team ~= GetTeam() then
		return false
	end
	return order.tier == "ask" and "ping" or "order"
end

-- A human hero (IsBot false). nil-safe; a unit with no IsBot (a stub) or one that cannot answer counts as a bot.
function Orders.IsHumanUnit(unit)
	if unit == nil or unit.IsBot == nil then
		return false
	end
	local ok, isBot = pcall(function()
		return unit:IsBot()
	end)
	return ok and isBot == false
end

-- mode_farm_generic.lua GetDesire: the camp this bot was sent to (a farm camp object { idx =, cattr = <spawner> })
-- and the desire, else nil.
function Orders.FarmCamp(bot)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.kind ~= "farm" or order.campObj == nil then
		return nil
	end
	if bot:GetActiveMode() == BOT_MODE_FARM then
		NoteObey(bot, order, entry)
	end
	return order.campObj, Desire(bot, order)
end

-- The waypoint of a regroup (Rules.REGROUP_OUT_DIST): walking home along `laneName` from `from`, the first lane point
-- that far from the enemy ancient; else our front tower of that lane; else 3000 toward our fountain. Also the unit
-- direction toward home there (for the walkers' slots) and where the waypoint came from.
local function RegroupWaypoint(from, laneName)
	local lane = LANE_OF[laneName]
	local enemyAncient = GetAncient(GetOpposingTeam())
	local home = Fu.GetTeamFountain()
	local along = lane ~= nil and GetAmountAlongLane(lane, from) or nil
	if along ~= nil and along.amount ~= nil and enemyAncient ~= nil then
		local fwd = GetLocationAlongLane(lane, math.min(1, along.amount + 0.05))
		local back = GetLocationAlongLane(lane, math.max(0, along.amount - 0.05))
		local step = (fwd ~= nil and back ~= nil and Dist(fwd, home) < Dist(back, home)) and 0.02 or -0.02
		local amount = along.amount
		for _ = 1, 50 do
			amount = amount + step
			if amount < 0 or amount > 1 then
				break
			end
			local point = GetLocationAlongLane(lane, amount)
			if point == nil then
				break
			end
			if GetUnitToLocationDistance(enemyAncient, point) >= Rules.REGROUP_OUT_DIST then
				local ahead = GetLocationAlongLane(lane, math.max(0, math.min(1, amount + step)))
				local dx, dy = home.x - point.x, home.y - point.y
				if ahead ~= nil and Dist(ahead, point) > 1 then
					dx, dy = ahead.x - point.x, ahead.y - point.y
				end
				local len = math.max(1, math.sqrt(dx * dx + dy * dy))
				return point, dx / len, dy / len, "lane"
			end
		end
	end
	local tower = FrontTower(GetTeam(), laneName or "mid")
	local point, how = nil, "tower"
	if tower ~= nil then
		point = tower:GetLocation()
	else
		point, how = Fu.AdjustLocationWithOffsetTowardsFountain(from, 3000), "fountain"
	end
	local dx, dy = home.x - point.x, home.y - point.y
	local len = math.max(1, math.sqrt(dx * dx + dy * dy))
	return point, dx / len, dy / len, how
end

-- A forced Roshan order's regroup (Rules.RegroupWanted), worked out once per order on the first think of one of its
-- bots (`bot`, for the log): the bots on the order in the enemy base, one waypoint for all of them (from the lane they
-- stand nearest to as a group) and a slot each (Rules.RegroupSlots; the one nearest the waypoint gets the slot nearest
-- home). It needs `needSeconds` for the detour (ExtendForRegroup). False when there is no regroup.
local function SetupRegroup(order, bot)
	local enemyAncient = GetAncient(GetOpposingTeam())
	if enemyAncient == nil then
		return false
	end
	local enemiesAlive = 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			enemiesAlive = enemiesAlive + 1
		end
	end
	local walkers, sumX, sumY = {}, 0, 0
	for id, entry in pairs(order.bots) do
		local unit = entry.unit
		if entry.state == "obey" and unit ~= nil and not unit:IsNull() and unit:IsAlive() then
			local inBase = GetUnitToUnitDistance(unit, enemyAncient) <= Rules.ENEMY_BASE_RADIUS
			if Rules.RegroupWanted(order.kind, order.tier, inBase, enemiesAlive) then
				local here = unit:GetLocation()
				walkers[#walkers + 1] = { id = id, unit = unit }
				sumX, sumY = sumX + here.x, sumY + here.y
			end
		end
	end
	if #walkers == 0 then
		return false
	end
	local centre = Vector(sumX / #walkers, sumY / #walkers, 0)
	local laneName = NearestLane(centre)
	local waypoint, dirX, dirY, how = RegroupWaypoint(centre, laneName)
	table.sort(walkers, function(a, b)
		return GetUnitToLocationDistance(a.unit, waypoint) < GetUnitToLocationDistance(b.unit, waypoint)
	end)
	local offsets = Rules.RegroupSlots(#walkers, dirX, dirY)
	local regroup = {
		at = waypoint,
		lane = laneName,
		how = how,
		startedAt = DotaTime(),
		slots = {},
		-- Per walker: { step = "waypoint"|"wait"|"go", arrivedAt = }; kept with the plan, so a repeated ping keeps it.
		steps = {},
		names = {},
		needSeconds = 0,
	}
	local longest = 0
	for k, walker in ipairs(walkers) do
		local slot = Vector(waypoint.x + offsets[k].x, waypoint.y + offsets[k].y, waypoint.z or 0)
		if not IsLocationPassable(slot) then
			slot = waypoint
		end
		regroup.slots[walker.id] = slot
		regroup.steps[walker.id] = {}
		regroup.names[#regroup.names + 1] = Short(walker.unit)
		local speed = math.max(200, walker.unit:GetCurrentMovementSpeed() or 300)
		longest = math.max(longest, (GetUnitToLocationDistance(walker.unit, slot) + Dist(slot, order.loc)) / speed)
	end
	regroup.needSeconds = longest + Rules.REGROUP_WAIT_SECONDS + Rules.FORCE_SLACK_SECONDS
	Log(
		"%s regroup-plan id=%d kind=%s lane=%s at=%.0f,%.0f how=%s walkers=%s enemiesAlive=%d",
		Short(bot),
		order.id,
		order.kind,
		laneName,
		waypoint.x,
		waypoint.y,
		how,
		table.concat(regroup.names, ","),
		enemiesAlive
	)
	return regroup
end

-- The order lasts long enough for the regroup's detour, up to Rules.FORCE_MAX_SECONDS from the order's start.
local function ExtendForRegroup(order, regroup)
	local untilAt = math.min(order.startedAt + Rules.FORCE_MAX_SECONDS, regroup.startedAt + regroup.needSeconds)
	order.untilAt = math.max(order.untilAt, untilAt)
end

-- mode_roshan_generic.lua Think: a bot of a forced Roshan order that started in the enemy base walks to its slot at
-- the regroup waypoint first, waits there for the other walkers (at most Rules.REGROUP_WAIT_SECONDS), then the
-- Roshan Think takes it to the pit as usual. True when it gave the bot an action. A walker that died, dropped off the
-- order or went on does not hold the others; one already out past the waypoint (after a retreat, a TP or a respawn,
-- Rules.RegroupPassed) goes on. A forced Roshan order that replaces one (the human pings again) keeps the running
-- plan while it is fresh (Rules.RegroupFresh), so the walkers keep their slots and their wait. Logs, when the step
-- changes: [SHy-PING] t= <hero> order-regroup step=waypoint|wait|go id= kind= at=<its slot> waited= others=<walkers
-- not there> dist= passed=; once per plan: <hero> regroup-plan id= kind= lane= at= how=lane|tower|fountain walkers=
-- enemiesAlive=; and <hero> regroup-keep id= plan-age= until= when a new order keeps the plan.
function Orders.RegroupThink(bot)
	local order = Orders.ForBot(bot)
	if order == nil or order.kind ~= "rosh" or order.tier == "ask" then
		return false
	end
	local now = DotaTime()
	if order.regroup == nil then
		local kept = state.regroupPlan
		if kept and Rules.RegroupFresh(now - kept.startedAt) then
			order.regroup = kept
			Log(
				"%s regroup-keep id=%d plan-age=%.0f until=%.0f",
				Short(bot),
				order.id,
				now - kept.startedAt,
				order.untilAt - now
			)
		else
			order.regroup = SetupRegroup(order, bot)
		end
		if order.regroup then
			ExtendForRegroup(order, order.regroup)
		end
		state.regroupPlan = order.regroup or nil
	end
	local regroup = order.regroup
	local id = bot:GetPlayerID()
	local slot = regroup and regroup.slots[id] or nil
	local mine = regroup and regroup.steps[id] or nil
	if slot == nil or mine == nil or mine.step == "go" then
		return false
	end
	if mine.arrivedAt == nil and GetUnitToLocationDistance(bot, slot) <= Rules.REGROUP_ARRIVE then
		mine.arrivedAt = now
	end
	local enemyAncient = GetAncient(GetOpposingTeam())
	local passed = mine.arrivedAt == nil
		and enemyAncient ~= nil
		and Rules.RegroupPassed(GetUnitToUnitDistance(bot, enemyAncient))
	local othersOut = 0
	for otherId, other in pairs(regroup.steps) do
		local entry = order.bots[otherId]
		if
			otherId ~= id
			and other.step ~= "go"
			and entry ~= nil
			and entry.state == "obey"
			and entry.unit ~= nil
			and not entry.unit:IsNull()
			and entry.unit:IsAlive()
			and GetUnitToLocationDistance(entry.unit, regroup.at) > Rules.REGROUP_JOIN
		then
			othersOut = othersOut + 1
		end
	end
	local step = Rules.RegroupStep(mine.arrivedAt, now, now - regroup.startedAt, othersOut, passed)
	if step ~= mine.step then
		Log(
			"%s order-regroup step=%s id=%d kind=%s at=%.0f,%.0f waited=%.1f others=%d dist=%.0f passed=%s",
			Short(bot),
			step,
			order.id,
			order.kind,
			slot.x,
			slot.y,
			mine.arrivedAt ~= nil and now - mine.arrivedAt or 0,
			othersOut,
			GetUnitToLocationDistance(bot, slot),
			passed and "yes" or "no"
		)
	end
	mine.step = step
	if step == "go" then
		return false
	end
	if GetUnitToLocationDistance(bot, slot) > 60 then
		bot:Action_MoveToLocation(slot)
	else
		bot:Action_ClearActions(false)
	end
	return true
end

-- A forced bot this far from the spot that walks logs why it did not TP (order-walk).
local WALK_LOG_DIST = 4000
local NEAR_WALK_DIST = 3000
-- No order TP with a visible enemy hero this close: it can interrupt the 3s channel (game 079, 0:35: Dark Willow's
-- Bramble Maze, cast on Largo's TP, rooted Spirit Breaker and broke his order TP; he never tried again). A map
-- estimate around cast ranges, not game data.
local TP_ENEMY_RADIUS = 1200
-- How far a bot walks per step to get clear of that enemy before it TPs.
local TP_CLEAR_STEP = 700

-- The nearest visible enemy hero within `radius` of the bot (illusions left out), or nil.
local function NearestEnemyHero(bot, radius)
	local best, bestDist = nil, radius
	for _, enemy in ipairs(bot:GetNearbyHeroes(radius, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local dist = GetUnitToUnitDistance(bot, enemy)
			if dist <= bestDist then
				best, bestDist = enemy, dist
			end
		end
	end
	return best
end

-- A step away from `enemy`, bent toward our fountain (our side), TP_CLEAR_STEP long.
local function StepClearOf(bot, enemy)
	local here, from, home = bot:GetLocation(), enemy:GetLocation(), Fu.GetTeamFountain()
	local ax, ay = here.x - from.x, here.y - from.y
	local hx, hy = home.x - here.x, home.y - here.y
	local al, hl = math.sqrt(ax * ax + ay * ay), math.sqrt(hx * hx + hy * hy)
	local dx, dy =
		(al > 0 and ax / al or 0) + (hl > 0 and hx / hl or 0), (al > 0 and ay / al or 0) + (hl > 0 and hy / hl or 0)
	local dl = math.sqrt(dx * dx + dy * dy)
	if dl <= 0 then
		return home
	end
	return Vector(here.x + dx / dl * TP_CLEAR_STEP, here.y + dy / dl * TP_CLEAR_STEP, here.z or 0)
end

-- "ready" / "cooldown" / "none": the bot's TP scroll or Boots of Travel (the items objective_travel.lua uses).
local function TpState(bot)
	local held = false
	for _, slot in ipairs({ 15, 0, 1, 2, 3, 4, 5 }) do
		local ok, item = pcall(function()
			return bot:GetItemInSlot(slot)
		end)
		if ok and item ~= nil then
			local name = item:GetName()
			if name == "item_tpscroll" or name == "item_travel_boots" or name == "item_travel_boots_2" then
				if item:IsFullyCastable() then
					return "ready"
				end
				held = true
			end
		end
	end
	return held and "cooldown" or "none"
end

-- A forced order (force near or force all, every kind): a TP (or Twin Gate) toward loc at once when it is clearly
-- faster than walking (objective_travel.lua: 8s saved; it prints [SHy-TRAVEL] ... for=order). Game 077: under a
-- force-all push Spirit Breaker (12857 away) walked 15s before the push mode's own TP rule fired, and Largo (10066)
-- walked and was caught, so push and defend call this too (Orders.TravelThink), before their modes walk. No TP under
-- Orders.LEAVE_HP or while hit by a hero (ObjectiveTravel.Go). A far bot that walks logs why, at most every 5s
-- (`order-walk why=enemy-near|low-hp|danger|rooted|no-scroll|cooldown|eta`). With a visible enemy hero within
-- TP_ENEMY_RADIUS it walks clear of it toward our side first; a TP that was broken is tried again once the guards
-- allow (`order-tp-retry try=`). True when it gave the bot an action (also while it channels the TP).
local function TravelFar(bot, order, loc)
	if order.tier == "ask" or loc == nil then
		return false
	end
	-- A TP being channelled: no other order on top of it (game 079: the push Think's moves must not cancel it).
	if bot:IsChanneling() or bot:HasModifier("modifier_teleporting") then
		return true
	end
	-- Within NEAR_WALK_DIST a TP (3s channel + 1s) cannot save the 8s objective_travel.lua asks for; skip the work.
	local dist = GetUnitToLocationDistance(bot, loc)
	if dist <= NEAR_WALK_DIST then
		return false
	end
	local hpOk = Fu.GetHP(bot) >= Orders.LEAVE_HP
	local entry = order.bots[bot:GetPlayerID()]
	local enemyNear = nil
	if hpOk and not bot:IsRooted() then
		local ok, _, how = pcall(ObjectiveTravel.Best, bot, loc)
		if ok and how == "tp" then
			-- A visible enemy hero near could break the channel: walk clear of it toward our side first, then TP.
			enemyNear = NearestEnemyHero(bot, TP_ENEMY_RADIUS)
			if enemyNear == nil and ObjectiveTravel.Go(bot, loc, "order") == true then
				-- Each TP started for this order (orders repeated until the channel starts count once: 4s apart); a
				-- second one is a retry after a broken channel (game 079).
				if entry ~= nil and DotaTime() - (entry.tpAt or -999) > 4 then
					entry.tpAt = DotaTime()
					entry.tpTries = (entry.tpTries or 0) + 1
					if entry.tpTries >= 2 then
						Log(
							"%s order-tp-retry id=%d kind=%s try=%d dist=%.0f",
							Short(bot),
							order.id,
							order.kind,
							entry.tpTries,
							dist
						)
					end
				end
				return true
			end
		elseif ok and ObjectiveTravel.Go(bot, loc, "order") == true then
			-- A Twin Gate.
			return true
		end
	end
	if enemyNear ~= nil then
		bot:Action_MoveToLocation(StepClearOf(bot, enemyNear))
	else
		-- Walking: enemy heroes waiting on the way and too few of ours with the bot. Stand instead of walking into
		-- them (Rules.WalkBlocked, #307); the order goes on once the way is clear, or ends on its timer. The retreat
		-- rules still take a bot they come for (the order's desire stays under a strong retreat).
		local here = bot:GetLocation()
		local ahead = here + (loc - here):Normalized() * math.min(dist, Rules.WALK_AHEAD)
		local foesAhead = #(Fu.GetLastSeenEnemiesNearLoc(ahead, Rules.WALK_FOES_RADIUS) or {})
		local alliesWithBot = #(Fu.GetAlliesNearLoc(here, 1200) or {})
		if Rules.WalkBlocked(foesAhead, alliesWithBot) then
			if DotaTime() >= (bot._orderWalkHoldLogAt or -999) then
				bot._orderWalkHoldLogAt = DotaTime() + 5
				Log(
					"%s order-walk-hold id=%d kind=%s tier=%s foes=%d allies=%d dist=%.0f at=%.0f,%.0f",
					Short(bot),
					order.id,
					order.kind,
					order.tier,
					foesAhead,
					alliesWithBot,
					dist,
					here.x,
					here.y
				)
			end
			bot:Action_ClearActions(false)
			return true
		end
	end
	if dist > WALK_LOG_DIST and DotaTime() >= (bot._orderWalkLogAt or -999) then
		bot._orderWalkLogAt = DotaTime() + 5
		local why = "eta"
		if enemyNear ~= nil then
			why = "enemy-near"
		elseif not hpOk then
			why = "low-hp"
		elseif bot:WasRecentlyDamagedByAnyHero(2) then
			why = "danger"
		elseif bot:IsRooted() then
			why = "rooted"
		else
			local tp = TpState(bot)
			if tp == "none" then
				why = "no-scroll"
			elseif tp == "cooldown" then
				why = "cooldown"
			end
		end
		Log(
			"%s order-walk id=%d kind=%s tier=%s why=%s dist=%.0f eta=%.0f",
			Short(bot),
			order.id,
			order.kind,
			order.tier,
			why,
			dist,
			ObjectiveTravel.Eta(bot, loc)
		)
	end
	return enemyNear ~= nil
end

-- Push.PushThink / Defend.DefendThink: a bot carrying out a forced push / defend order on `lane` TPs toward the
-- order's spot first when that is clearly faster (TravelFar). True when it gave the bot an action (the mode's own
-- Think then waits).
function Orders.TravelThink(bot, kind, lane)
	local order = state.order
	if order == nil or order.kind ~= kind or order.tier == "ask" or LANE_OF[order.lane] ~= lane then
		return false
	end
	local entry = order.bots[bot:GetPlayerID()]
	if entry == nil or entry.state ~= "obey" or entry.unit ~= bot then
		return false
	end
	return TravelFar(bot, order, order.loc)
end

-- mode_farm_generic.lua Think: walk to the ordered camp first (farm's own camp code then clears it, with the
-- hero's spells); without this the bot would stop for nearer lane creeps on the way (game 074 Alchemist).
-- A forced order goes by TP when that is clearly faster (TravelFar, objective_travel.lua, as the Roshan rally does).
function Orders.FarmThink(bot)
	local order = state.order
	if order == nil or order.kind ~= "farm" or order.camp == nil then
		return false
	end
	local entry = order.bots[bot:GetPlayerID()]
	if entry == nil or entry.state ~= "obey" or entry.unit ~= bot then
		return false
	end
	if GetUnitToLocationDistance(bot, order.camp.location) > 900 then
		if TravelFar(bot, order, order.camp.location) then
			return true
		end
		bot:Action_MoveToLocation(order.camp.location)
		return true
	end
	return false
end

-- The attack override: the ordered focus target when this bot can reach it within ~2s, else nil.
function Orders.FocusTarget(bot, attackRange)
	local order, entry = Orders.ForBot(bot)
	if order == nil or not TARGET_KINDS[order.kind] then
		return nil
	end
	local target = order.target
	if not Fu.IsValidHero(target) or not target:CanBeSeen() or not Fu.CanBeAttacked(target) then
		return nil
	end
	local gap = GetUnitToUnitDistance(bot, target) - (attackRange or bot:GetAttackRange())
	if gap > bot:GetCurrentMovementSpeed() * 2 then
		return nil
	end
	NoteObey(bot, order, entry)
	return target
end

local function TargetOf(order)
	local target = order.target
	if Fu.IsValidHero(target) and target:CanBeSeen() then
		return target
	end
	if order.targetId ~= nil then
		return VisibleEnemyHero(order.loc, 1500, order.targetId)
	end
	return nil
end

-- Normal chase limits for a gank or chase: no tower dive alone, not into more enemies than we have there. A forced
-- order skips the outnumbered limit (the human insisted, and a force brings more bots), not the tower dive.
local function ChaseStopWhy(bot, order, target)
	if order.kind ~= "gank" and order.kind ~= "chase" then
		return nil
	end
	local targetLoc = target ~= nil and target:GetLocation() or order.loc
	local allies = #(Fu.GetAlliesNearLoc(bot:GetLocation(), 1600) or {})
	for _, building in pairs(GetUnitList(UNIT_LIST_ENEMY_BUILDINGS) or {}) do
		if
			building ~= nil
			and not building:IsNull()
			and building:IsAlive()
			and string.find(building:GetUnitName(), "tower") ~= nil
			and GetUnitToLocationDistance(building, targetLoc) <= 800
			and allies < 3
		then
			return "tower-dive"
		end
	end
	if order.tier == "ask" and #(Fu.GetLastSeenEnemiesNearLoc(targetLoc, 1200) or {}) > allies + 1 then
		return "outnumbered"
	end
	return nil
end

-- mode_assemble_generic.lua GetDesire: the desire for the kinds the assemble mode carries out, else nil.
-- A danger ping's back-off comes first, at DangerBackoff (#222: at 0.80 it never beat the push that held the bots
-- near the spot; since 2026-12-23 it also outbids a chase, farm or Roshan take); the order the bot is on waits
-- meanwhile (Orders.ForBot).
function Orders.AssembleDesire(bot)
	local danger, dangerEntry = DangerFor(bot)
	if danger ~= nil then
		return YieldToDodge(bot, nil, DangerBackoff(bot, danger, dangerEntry))
	end
	local order, entry = Orders.ForBot(bot)
	-- Outnumbered on the way of a forced order (#306): out of their reach first, whatever the order's kind.
	if order ~= nil and OnWayYield(bot, order) and OnWayBackWanted(bot) then
		return OnWayBackDesire(bot, order, entry)
	end
	if order == nil or not ASSEMBLE_KINDS[order.kind] then
		return nil
	end
	local kind = order.kind
	if kind == "group" then
		if order.from == nil or not order.from:IsAlive() then
			LeaveOrder(order, entry, "human-dead")
			return nil
		end
		if GetUnitToUnitDistance(bot, order.from) <= 500 then
			return nil
		end
		return Desire(bot, order)
	end
	-- A bot fighting there switches through the attack mode (FocusTarget, with its spells) and is not pulled out of
	-- its fight; this mode only brings the bots that are not fighting.
	if (kind == "focus" or kind == "chase") and InFight(bot) then
		return nil
	end
	if TARGET_KINDS[kind] then
		local target = TargetOf(order)
		local stopWhy = ChaseStopWhy(bot, order, target)
		if stopWhy ~= nil then
			LeaveOrder(order, entry, stopWhy)
			return nil
		end
		-- Already fighting it in the attack mode (with this target, FocusTarget): a lower desire keeps the attack mode,
		-- which casts the hero's spells; the assemble mode walks to the target and hits it otherwise.
		if
			target ~= nil
			and bot:GetActiveMode() == BOT_MODE_ATTACK
			and GetUnitToUnitDistance(bot, target) <= bot:GetAttackRange() + bot:GetCurrentMovementSpeed() * 2
		then
			return 0.4
		end
	end
	return Desire(bot, order)
end

-- mode_assemble_generic.lua Think: carries out the order. Returns true when it gave the bot an action.
function Orders.AssembleThink(bot)
	local danger, dangerEntry = DangerFor(bot)
	if danger ~= nil then
		NoteObey(bot, danger, dangerEntry)
		bot:Action_MoveToLocation(Fu.VectorAway(bot:GetLocation(), danger.loc, 800))
		return true
	end
	local order, entry = Orders.ForBot(bot)
	if order ~= nil and OnWayYield(bot, order) and OnWayBackWanted(bot) then
		OnWayBackThink(bot, order, entry)
		return true
	end
	if order == nil or not ASSEMBLE_KINDS[order.kind] then
		return false
	end
	NoteObey(bot, order, entry)
	local kind = order.kind
	if kind == "group" then
		if order.from ~= nil and order.from:IsAlive() then
			if TravelFar(bot, order, order.from:GetLocation()) then
				return true
			end
			bot:Action_MoveToLocation(order.from:GetLocation() + RandomVector(150))
			return true
		end
		return false
	end
	local target = TARGET_KINDS[kind] and TargetOf(order) or nil
	if target ~= nil then
		order.loc = target:GetLocation()
		if GetUnitToUnitDistance(bot, target) <= bot:GetAttackRange() + 200 then
			bot:Action_AttackUnit(target, true)
		elseif not TravelFar(bot, order, target:GetLocation()) then
			bot:Action_MoveToLocation(target:GetLocation())
		end
		return true
	end
	local dist = GetUnitToLocationDistance(bot, order.loc)
	if kind == "chase" and order.targetId ~= nil then
		local info = GetHeroLastSeenInfo(order.targetId)
		local seen = info ~= nil and info[1] or nil
		if seen ~= nil and seen.location ~= nil and seen.time_since_seen <= 3 then
			order.loc = seen.location
		end
	end
	if kind == "fog" then
		-- Scout: from the edge of vision the spot is seen; nothing there ends the order. Alone, on a request, with 2+
		-- enemy heroes missing: wait at the edge for one more ally (maintainer, 2026-11-23).
		local vision = math.max(600, bot:GetCurrentVisionRange() or 1200)
		if IsLocationVisible(order.loc) and dist <= vision then
			LeaveOrder(order, entry, "nothing-there")
			return false
		end
		if order.tier == "ask" and dist <= vision * 1.1 and MissingEnemies() >= 2 then
			local allies = #(Fu.GetAlliesNearLoc(bot:GetLocation(), 1200) or {})
			if allies <= 1 then
				if not entry.waitLogged then
					entry.waitLogged = true
					Log("%s fog-wait id=%d why=alone-missing missing=%d", Short(bot), order.id, MissingEnemies())
				end
				bot:Action_MoveToLocation(bot:GetLocation())
				return true
			end
		end
	end
	if dist <= 250 then
		LeaveOrder(order, entry, kind == "move" and "arrived" or "nothing-there")
		return false
	end
	if TravelFar(bot, order, order.loc) then
		return true
	end
	bot:Action_MoveToLocation(order.loc)
	return true
end

return Orders
