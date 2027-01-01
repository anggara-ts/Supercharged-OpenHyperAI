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
--   * What a ping means comes from what it is on (Rules.Classify). A normal ping: an enemy hero (focus in a fight,
--     gank elsewhere), an enemy building or wave near their tower (push), our building or a wave coming to ours
--     (defend), a neutral camp (one bot, a core first, clears it), Roshan's pit, or fog (chase a hero seen there a
--     moment ago, or scout). A non-normal ping is a click on a unit or the X-ping on the ground, told apart by the
--     distance (Rules.DIRECT_CLICK_RADIUS, Rules.BuildingClickRadius): by an enemy hero, on Roshan or on a building
--     it is about that target;
--     anywhere else, beside the pit, a building, a camp or an enemy wave too, it is "danger": the bots near it back
--     off for a few seconds, on top of the running order (it does not replace it).
--   * A danger ping at the Roshan pit also calls the take off (maintainer, 2026-12-25): a running Roshan order ends
--     and the whole team stays off him for Rules.ROSH_OFF_SECONDS, unless a human calls Roshan again
--     (Orders.RoshCalledOff). The Tormentor has the same rule (Rules.TORMENTOR_OFF_SECONDS, Orders.TormentorCalledOff).
--   * A normal ping at the Tormentor (or a click on it) sends the whole team there (maintainer, game 253: "I pinged,
--     teleported to bottom but they left me"): they gather, go to the other corner when it is about to move there, and
--     hit it once enough are there (KeepTormentor). The Tormentor mode carries it out (Orders.TormentorDesire).
--   * One inside the enemy base calls the siege off (maintainer, game 253: "seconds later continue pushing"): every bot in
--     there walks out toward our side, and nobody pushes a lane that leads into it for Rules.BASE_OFF_SECONDS, unless a
--     human orders that push again (Orders.BaseHeld).
--   * A single ping on an enemy at a tower the bots defend takes those defenders too (maintainer, 2026-12-25: "yes
--     answer the ping"): the order stands in for their defend mode until the enemy is dead or away from the tower, then
--     they defend again (Rules.DefendsThere, Orders.DefenderDesire).
--   * The modes read the order through the hooks below: Push.GetPushDesire (push), Defend.GetDefendDesire
--     (defend), mode_farm_generic.lua (camp), mode_roshan_generic.lua (rosh), the attack override (focus target)
--     and mode_assemble_generic.lua (gank, chase, fog, group, danger, move; it also runs Tick).
-- The module is shared by the team's bots (as bots/lib/systems/role.lua is), so one order serves all of them.
--
-- Logs: [SHy-PING] t= <hero> order kind= from= via=ping|insist|chat tier=ask|force-near|force-all count= lane=
-- target= verdict=go|refuse|queue why= responders= queued= reply= replies= cands=<hero>:<answer>[/<state>]:<dist>,...
-- (danger: affected=) once per order; per bot obey ack=yes|no [defends=<the lane it defended>] / queue why= / ignore why= /
-- done why= (left-tower: a defender whose target left its tower), and <hero> said id= reply=
-- for every chat reply. A bot whose order gives way to Valve's dodge (#225): <hero> yield id= to=evasive des= evasive=
-- order= tier= (at the start, then every 3s), and <hero> resume id= after=evasive held= des= when the dodge ends. A forced bot that goes by TP prints [SHy-TRAVEL] ... for=order; a far one that walks
-- order-walk why=. A quick ping that did not chain: <human> insist-miss dist= age= kind= lane=. A ping at our
-- fountain: skip why=own-fountain near=spawn|building; the fountain building once found: fountain-building at=.
-- While `!wardrec` is on (#523): skip why=wardrec at= for every ping (a ward spot, bots/lib/systems/ward_record.lua).
-- A ping on the spot where the hero order's target just died (Rules.OnTargetDeathSpot): skip why=target-dead-spot
-- target= age= dist= at= spot=seen|last-seen|order (where his last spot came from) id=<the order>, once per ping.
-- Every non-normal ping that was read, with the distances it was read by: <human> x-ping kind= roshDist=<to Roshan, -:
-- not seen> roshSeen=yes|no pitDist= building=<the nearest one in range|-> buildingDist= clickR=<its click radius>
-- campDist= heroDist=<the enemy
-- hero in range|-> tormDist=<to the Tormentor's spot> tormSeen=yes|no (that spot is in sight). A danger ping at the
-- pit: <hero> rosh-off secs= by=<human> id=<the danger ping> renewed=yes|no, a Roshan order it ends: done
-- why=danger-ping, and <hero> rosh-off-end why=timeout|called by=<human> held=<s>. By the Tormentor the same:
-- tormentor-off, tormentor-off-end. In the enemy base (the x-ping line's ancientDist=): base-off, <hero> push-held
-- why=base-off lane= des=<the push it was in> once per bot, done ... out=<how far from their Ancient it got>, and base-off-end
-- why=timeout|called|enemies-dead ... inside=<seconds our bots were in there after the walk out, summed over the bots>
-- who=<bot>:<seconds>:<its mode then>,... pulled=<walks out started after the ping>. While it runs, a bot that comes in:
-- <hero> base-out id=<the danger ping> mode= des=<that mode's desire> dist=<from their Ancient> state=, and its end
-- base-out-end id= why=out|human-order|ignore|back-off|dead held= dist=.
-- A Tormentor order: the order line's lane= (its corner) and in=<seconds until it is there, 0: now>;
-- <hero> tormentor-held id= mode= des= order= asked=<what the order's mode asked last: its desire, or fight> (a called
-- bot that another mode has held for 3 s, once per mode); <hero> tormentor-outbid id= mode=roam des= order= (the order
-- outbids Valve's roam that holds the bot, Rules.TormentorLatch; once per mode); <hero> tormentor-roam-off id= des=
-- (the team roam stands down for a called bot, Orders.TormentorRoamOff; once per order);
-- <hero> tormentor-corner id= to= in= (it moves, or moved); <hero> tormentor-renew id= tier= count= (another ping);
-- <hero> tormentor-start id= why= here= cores= coming= after=<seconds since the ping>;
-- <human> tormentor-end id= why=taken|not-there|timeout|... lane= most=<ours there at once> hit=<seconds from the first
-- hit to the last> after=. The team's own call gave up meanwhile: <hero> tormentor-gave-up id= retryIn= (then done
-- why=gave-up); a bot back after low HP or a retreat: <hero> rejoin-power id= kind= after= ok=yes|no|skip why= (no:
-- done why=too-weak). A bot that held its walk for enemy heroes and then retreats: <hero> met-enemy id= kind= tier=
-- why= held= (done why=met-enemy). A forced ping refused again for the reason still queued: - keep id= reply=
-- why=same-refusal was= (the order line: quiet=same-refusal); a busy line that names another ping: said ... named=.
-- A Roshan or Tormentor request refused while our buildings are under a real push (Rules.DefendFirst): <hero> refuse
-- id= kind= why=defend-first lane=<lane|base> at=<building|forecast-tN> foes= src=building|forecast when=ping|walk
-- (walk: a running request that ends with it, done why=defend-first).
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
local TormentorRules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")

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
	-- DotaTime() when the team's last line per reply key is said (Rules.RefusalAllowed: the same line once per 30 s
	-- unless the last line is 5 s old, another one at once), no entry: not said yet.
	refusalAt = {},
	-- The human's current ping burst (Rules.PingBurst: one line per burst), nil: none yet.
	burst = nil,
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
	-- What a danger ping called off (CALL_OFFS), by objective, "rosh", "tormentor" and "base": { by = <human>, at =,
	-- untilAt = } in DotaTime() (Orders.RoshCalledOff, Orders.TormentorCalledOff, Orders.BaseHeld).
	callOffs = {},
	-- Our fountain building's location once found (OwnFountainBuilding), and when it was last looked for.
	fountainBuilding = nil,
	fountainLookAt = nil,
	-- Pings whose order was refused as too weak (Rules.NoteRefusedPing): no "go" for the Tormentor mode's own call.
	refusedPings = nil,
	-- The last defend-first read (DefendFirstRead): { at = DotaTime(), push = Rules.DefendFirst's answer }.
	defendFirst = nil,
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

-- Our buildings the defend-first read counts at (Rules.DefendFirst): towers, barracks, the T4s and the Ancient, with
-- their lane (nil: the T4s and the Ancient).
local DEFEND_FIRST_BUILDINGS = {
	{ "tower", TOWER_TOP_1, "top" },
	{ "tower", TOWER_TOP_2, "top" },
	{ "tower", TOWER_TOP_3, "top" },
	{ "tower", TOWER_MID_1, "mid" },
	{ "tower", TOWER_MID_2, "mid" },
	{ "tower", TOWER_MID_3, "mid" },
	{ "tower", TOWER_BOT_1, "bot" },
	{ "tower", TOWER_BOT_2, "bot" },
	{ "tower", TOWER_BOT_3, "bot" },
	{ "rax", BARRACKS_TOP_MELEE, "top" },
	{ "rax", BARRACKS_TOP_RANGED, "top" },
	{ "rax", BARRACKS_MID_MELEE, "mid" },
	{ "rax", BARRACKS_MID_RANGED, "mid" },
	{ "rax", BARRACKS_BOT_MELEE, "bot" },
	{ "rax", BARRACKS_BOT_RANGED, "bot" },
	{ "tower", TOWER_BASE_1, nil },
	{ "tower", TOWER_BASE_2, nil },
}
-- The defend-first read is kept this long for the team (seconds of game time): a ping reads it once, a running order
-- at most this often.
local DEFEND_FIRST_READ_SECONDS = 1

-- Our buildings under a real push (Rules.DefendFirst), read at most every DEFEND_FIRST_READ_SECONDS for the team: the
-- enemy heroes' last-seen spots (Rules.DEFEND_FIRST_SEEN seconds) first, and the buildings only when enough of them are
-- seen; the team's defend forecast (defend_forecast.lua DefendForecast.HeroPush) besides. nil: no push.
local function DefendFirstRead()
	local now = DotaTime()
	local kept = state.defendFirst
	if kept ~= nil and now >= kept.at and now - kept.at < DEFEND_FIRST_READ_SECONDS then
		return kept.push
	end
	local spots = {}
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if
				seen ~= nil
				and seen.location ~= nil
				and (seen.time_since_seen or math.huge) < Rules.DEFEND_FIRST_SEEN
			then
				spots[#spots + 1] = seen.location
			end
		end
	end
	local sites = {}
	if #spots >= math.min(Rules.DEFEND_FIRST_FOES, Rules.DEFEND_FIRST_ANCIENT_FOES) then
		local team = GetTeam()
		for _, entry in ipairs(DEFEND_FIRST_BUILDINGS) do
			local building = nil
			if entry[2] ~= nil and entry[1] == "tower" then
				building = GetTower(team, entry[2])
			elseif entry[2] ~= nil then
				building = GetBarracks(team, entry[2])
			end
			if building ~= nil and not building:IsNull() and building:IsAlive() then
				sites[#sites + 1] = {
					lane = entry[3],
					name = (string.gsub(building:GetUnitName() or "-", "npc_dota_", "")),
					foes = Rules.FoesNear(spots, building:GetLocation(), Rules.DEFEND_FIRST_RADIUS),
				}
			end
		end
		local ancient = GetAncient(team)
		if ancient ~= nil and not ancient:IsNull() and ancient:IsAlive() then
			sites[#sites + 1] = {
				name = "ancient",
				foes = Rules.FoesNear(spots, ancient:GetLocation(), Rules.DEFEND_FIRST_ANCIENT_RADIUS),
				need = Rules.DEFEND_FIRST_ANCIENT_FOES,
			}
		end
	end
	local forecast = nil
	local okLoad, Forecast = pcall(require, GetScriptDirectory() .. "/lib/systems/defend_forecast")
	if okLoad and type(Forecast) == "table" and Forecast.HeroPush ~= nil then
		local okRead, read = pcall(Forecast.HeroPush)
		forecast = okRead and read or nil
	end
	local push = Rules.DefendFirst(sites, forecast)
	state.defendFirst = { at = now, push = push }
	return push
end

-- The [SHy-PING] line of a defend-first refusal (`when`: ping, or walk for a running order it ends).
local function LogDefendFirst(unit, id, kind, push, when)
	Log(
		"%s refuse id=%d kind=%s why=defend-first lane=%s at=%s foes=%d src=%s when=%s",
		Short(unit),
		id,
		kind,
		tostring(push.lane),
		tostring(push.at),
		push.foes or 0,
		tostring(push.src),
		when
	)
end

-- From `loc` to the enemy Ancient (nil: we don't have it).
local function EnemyAncientDist(loc)
	local ancient = GetAncient(GetOpposingTeam())
	return ancient ~= nil and GetUnitToLocationDistance(ancient, loc) or nil
end

-- Does `member` run from something? Fu.IsRetreating also counts a farm mode above 0.7, and a request about a camp puts the
-- bot in the farm mode at 0.75: every single ping on a camp ended itself (`done kind=farm why=retreat`, mostly within a
-- second; 29 such pings in 45 games, none cleared its camp, only repeated pings did). A farming bot only runs from a
-- Rupture, the one part of Fu.IsRetreating that holds in every mode.
local function IsLeaving(member)
	if member:GetActiveMode() ~= BOT_MODE_FARM then
		return Fu.IsRetreating(member)
	end
	return member:HasModifier("modifier_bloodseeker_rupture") and member:WasRecentlyDamagedByAnyHero(2.0)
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
	{ BOT_MODE_ASSEMBLE_WITH_HUMANS, "tormentor" },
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
	elseif order.kind == "tormentor" then
		return BOT_MODE_ASSEMBLE_WITH_HUMANS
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

-- The spread pass's push group (spread.lua; lazy, read only for a Tormentor request).
local Spread = nil

-- tormentor: the state is for a Tormentor request (wantMode is the Tormentor mode, or the order's rejoin check): a bot
-- in the push group of 4+ the bots' own Tormentor call waits for is busy with it (Spread.PushGroupBusy; maintainer
-- 2027-01-01 on #518) and stays out with "Pushing <lane>".
local function BotState(member, wantMode, tormentor)
	local alive = member:IsAlive()
	local pushGroup = nil
	if alive and (tormentor or (wantMode ~= nil and wantMode == BOT_MODE_ASSEMBLE_WITH_HUMANS)) then
		Spread = Spread or require(GetScriptDirectory() .. "/lib/systems/spread")
		pushGroup = Spread.PushGroupBusy(member)
	end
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
		retreating = alive and IsLeaving(member),
		inFight = inFight,
		losing = losing,
		holdingBase = holdingBase,
		pushGroup = pushGroup,
		busy = alive and BusyMode(member, wantMode) or nil,
	})
end

-- The lane whose tower `member` defends: the one of its defend mode, or the one it left for the order it is on now.
local function DefendLaneOf(member)
	local name = BUSY_MODE_NAMES[member:GetActiveMode()]
	local lane = name ~= nil and name:match("^defend%-(%a+)$") or nil
	if lane == nil and state.order ~= nil then
		local entry = state.order.bots[member:GetPlayerID()]
		lane = entry ~= nil and entry.state == "obey" and entry.defendLane or nil
	end
	return lane
end

-- Our lanes with a building within Rules.DEFENDED_RADIUS of `loc`: lane name -> the nearest one's location; nil for none.
local function DefendedLanes(loc)
	local lanes, dists = nil, {}
	for _, building in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
		if building ~= nil and not building:IsNull() and building:IsAlive() then
			local lane = Rules.BuildingInfo(building:GetUnitName())
			local dist = lane ~= nil and GetUnitToLocationDistance(building, loc) or math.huge
			if dist <= Rules.DEFENDED_RADIUS and dist < (dists[lane] or math.huge) then
				lanes = lanes or {}
				lanes[lane], dists[lane] = building:GetLocation(), dist
			end
		end
	end
	return lanes
end

-- A chase, not a trade (Rules.Answer: an X-ping pulls it off): going on someone, not hit by a hero lately (the same
-- 2.5 s InFight reads).
local function IsChasing(member)
	return Fu.IsGoingOnSomeone(member) and not member:WasRecentlyDamagedByAnyHero(2.5)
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
		-- The active mode's short name (the order line's cands=) and the lane of a push it is in (Rules.PickResponders:
		-- a bot pushing the ordered lane is at it; game 276, t=2799).
		local mode = alive and BUSY_MODE_NAMES[member:GetActiveMode()] or nil
		list[#list + 1] = {
			id = member:GetPlayerID(),
			unit = member,
			dist = alive and GetUnitToLocationDistance(member, loc) or math.huge,
			state = BotState(member, wantMode),
			core = Fu.IsCore(member),
			lane = LANE_NAME[member:GetAssignedLane()],
			hp = alive and Fu.GetHP(member) or 0,
			channeling = alive and member:IsChanneling(),
			defendLane = alive and DefendLaneOf(member) or nil,
			onLane = onLane,
			chasing = alive and IsChasing(member),
			inBase = alive and (EnemyAncientDist(member:GetLocation()) or math.huge) < Rules.BASE_OUT,
			mode = mode,
			pushLane = mode ~= nil and mode:match("^push%-(%a+)$") or nil,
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

-- The visible enemy hero (or only player `playerId`'s) nearest to `loc` within `radius`, and his distance, or nil.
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
	if best == nil then
		return nil
	end
	return best, bestDist
end

-- Roshan while we see him alive, else nil. It scans the neutral creeps, so only a new ping asks (Orders.ReadSpot).
local function SeenRoshan()
	for _, creep in pairs(GetUnitList(UNIT_LIST_NEUTRAL_CREEPS) or {}) do
		if Fu.IsValid(creep) and creep:GetUnitName() == "npc_dota_roshan" then
			return creep
		end
	end
	return nil
end

-- The Tormentor's corner in the day or the night half: its spot, our waiting spot for it and the lane it is at.
local function TormentorCorner(half)
	local spot = Fu.GetTormentorLocation(GetTeam(), half)
	return {
		half = half,
		spot = spot,
		wait = Fu.GetTormentorWaitingLocation(GetTeam(), half),
		lane = spot.x > spot.y and "bot" or "top",
	}
end

-- How far `loc` is from the Tormentor and from our waiting spot for it, and whether we see its spot. Shortly before and
-- after it changes its corner (Rules.TORMENTOR_SLACK) the other corner counts too, when it is the nearer one: nobody
-- sees the Tormentor there, so a ping there is no click on it.
local function TormentorFacts(loc)
	local half, left = TormentorRules.Half(DotaTime()), TormentorRules.CornerLeft(DotaTime())
	local corner = TormentorCorner(half)
	local spotDist, waitDist = Dist(corner.spot, loc), Dist(corner.wait, loc)
	if left <= Rules.TORMENTOR_SLACK or left >= TormentorRules.HALF_SECONDS - Rules.TORMENTOR_SLACK then
		local other = TormentorCorner(half == "day" and "night" or "day")
		local otherSpot, otherWait = Dist(other.spot, loc), Dist(other.wait, loc)
		if math.min(otherSpot, otherWait) < math.min(spotDist, waitDist) then
			return otherSpot, otherWait, false
		end
	end
	return spotDist, waitDist, IsLocationVisible(corner.spot)
end

-- May the Tormentor be up? Not before its first spawn, and not within a respawn of our own last take
-- (tormentor_taken_at). A spot seen empty does not count: the enemy took it some time before that, and the human sees
-- its timer on the minimap.
local function TormentorMaybeUp()
	local takenAt = 0
	for _, member in ipairs(Members(true)) do
		takenAt = math.max(takenAt, member.tormentor_taken_at or 0)
	end
	return TormentorRules.SpawnUp(DotaTime(), Fu.IsModeTurbo(), takenAt)
end

-- One of ours at the Tormentor's corner: near our waiting spot, or near it.
local function AtTormentor(unit, corner)
	return GetUnitToLocationDistance(unit, corner.wait) <= 1600
		or GetUnitToLocationDistance(unit, corner.spot) <= Rules.TORMENTOR_LOOK
end

-- Our heroes at `corner`, the human too: { here =, cores =, unit = <the Tormentor, when one of them sees it>, hitting
-- =, humanHits =, looks = (one is near enough to say it is not there) }.
local function ReadTormentor(corner)
	local read = { here = 0, cores = 0 }
	for _, bots in ipairs({ true, false }) do
		for _, member in ipairs(Members(bots)) do
			if member:IsAlive() and AtTormentor(member, corner) then
				read.here = read.here + 1
				read.cores = read.cores + (Fu.IsCore(member) and 1 or 0)
				read.looks = read.looks or GetUnitToLocationDistance(member, corner.spot) <= Rules.TORMENTOR_LOOK
				if read.unit == nil then
					for _, creep in ipairs(member:GetNearbyNeutralCreeps(1600) or {}) do
						if Fu.IsTormentor(creep) then
							read.unit = creep
							break
						end
					end
				end
				if Fu.IsTormentor(member:GetAttackTarget()) and Fu.IsAttacking(member) then
					read.hitting = true
					read.humanHits = read.humanHits or not bots
				end
			end
		end
	end
	return read
end

-- mode_assemble_with_humans_generic.lua: is this ping a human's "go" for the Tormentor (Rules.CallsTormentor)? Not while
-- the order tick has not read it yet (Rules.PingUndecided), and not when its order was refused as too weak
-- (Rules.RefusalBlocksGo; `[SHy-TORMENTOR] human-go-skip`, once per ping). `bot`: the asking bot, for the log line.
function Orders.CallsTormentor(ping, bot)
	if not Rules.CallsTormentor(ping.normal_ping, TormentorFacts(ping.location)) then
		return false
	end
	if Rules.PingUndecided(ping.time, state.lastPingTime, GameTime(), PING_FRESH_SECONDS) then
		return false
	end
	local refused = Rules.RefusedPing(state.refusedPings, ping)
	if refused == nil then
		return true
	end
	if not refused.logged then
		refused.logged = true
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s human-go-skip why=refused:%s id=%s age=%.1f",
				DotaTime(),
				Short(bot),
				refused.why,
				tostring(refused.id),
				GameTime() - ping.time
			)
		)
	end
	return false
end

-- StartPingOrder: a ping whose order Orders.Start refused as too weak is remembered (Rules.NoteRefusedPing), so it is
-- no "go" for the Tormentor mode's own call (Orders.CallsTormentor).
function Orders.NoteRefusal(ping, verdict, why, id)
	if Rules.RefusalBlocksGo(verdict, why) then
		state.refusedPings = Rules.NoteRefusedPing(state.refusedPings, ping, why, id, GameTime())
	end
end

-- Facts about a ping spot for Rules.Classify, and what was found there. Runs once per new ping (StartPingOrder).
function Orders.ReadSpot(loc, normal)
	local facts = { normal = normal, visible = IsLocationVisible(loc) }
	local found = {}
	local enemy, heroDist = VisibleEnemyHero(loc, Rules.HERO_RADIUS)
	facts.heroDist = heroDist
	if enemy ~= nil then
		facts.enemyHero = true
		facts.enemyHeroInFight = AllyFightingNear(enemy)
		found.target, found.targetId = enemy, enemy:GetPlayerID()
	end
	local roshLoc = Fu.GetCurrentRoshanLocation()
	facts.pitDist = roshLoc ~= nil and Dist(roshLoc, loc) or nil
	if facts.pitDist ~= nil and facts.pitDist <= Rules.ROSHAN_RADIUS then
		facts.roshan = true
	end
	-- Roshan himself matters for a non-normal ping only: a click on him, or the X-ping beside him.
	local roshan = not normal and SeenRoshan() or nil
	facts.roshanDist = roshan ~= nil and GetUnitToLocationDistance(roshan, loc) or nil
	facts.tormentorUp = TormentorMaybeUp()
	facts.tormentorDist, facts.tormentorWaitDist, facts.tormentorVisible = TormentorFacts(loc)
	facts.enemyAncientDist = EnemyAncientDist(loc)
	local enemyBuilding, enemyDist, enemyLane, enemyTier =
		NearestBuilding(UNIT_LIST_ENEMY_BUILDINGS, loc, Rules.ENEMY_BUILDING_RADIUS)
	local ourBuilding, ourDist, ourLane, ourTier =
		NearestBuilding(UNIT_LIST_ALLIED_BUILDINGS, loc, Rules.OUR_BUILDING_RADIUS)
	facts.enemyBuildingDist, facts.ourBuildingDist = enemyDist, ourDist
	-- Tier 5 is the Ancient (Rules.BuildingInfo).
	facts.enemyIsAncient, facts.ourIsAncient = enemyTier == 5, ourTier == 5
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
	return Rules.AckKey(order.kind, order.lane, target ~= nil, order.lanePush), { lane = order.lane, target = target }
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
-- fill-ins of a "what I do" line (AckLine), or nil. Returns the queued reply.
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
	if key ~= nil then
		-- Counts for the team's limit of this line now, at the time it is said; restored if a reason is dropped unsaid
		-- (DropRefusals).
		reply.prevRefusalAt = state.refusalAt[key]
		state.refusalAt[key] = DotaTime() + (delay or 0)
	end
	state.replies[#state.replies + 1] = reply
	return reply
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

-- A repeated ping forced the order: the reasons for the ping before it (`orderId`, its order; nil: every order) not
-- said yet are dropped (the bots go after all). Another order's line stays (live game 6ef1f7d, t=2836: a forced fog ping
-- dropped the reason a move order that was lost a second before had queued). A dropped line opens its ping burst
-- again, so the forced order says its own (Rules.PingBurst).
local function DropRefusals(orderId)
	local kept, nextAt = {}, -999
	for _, reply in ipairs(state.replies) do
		if Rules.IsRefusalKey(reply.key) and (orderId == nil or reply.orderId == orderId) then
			if reply.key ~= nil then
				state.refusalAt[reply.key] = reply.prevRefusalAt
			end
			if reply.burst ~= nil then
				reply.burst.replied, reply.burst.saidAt = false, nil
			end
			Log("- drop id=%d kind=%s reply=%s why=forced", reply.orderId, reply.kind, reply.key)
		else
			kept[#kept + 1] = reply
			nextAt = math.max(nextAt, reply.at + REPLY_GAP_SECONDS)
		end
	end
	state.replies = kept
	state.replyNextAt = nextAt
end

-- A repeated ping forced order `newId` (Orders.Start; `prevId`: the order of the ping before it). When it is refused
-- again with the reason the earlier ping still has queued (Rules.InsistKeeps), that line stays (its time and its
-- speaker) and now belongs to `newId`, so the next ping of the chain finds it too; returns it (nothing new is queued
-- then). Else the earlier reasons are dropped (DropRefusals) and nil is returned.
-- Logs [SHy-PING] - keep id=<newId> reply= why=same-refusal was=<the order it was queued for>.
local function KeepOrDropRefusals(prevId, newId, verdict, newKey)
	local held, heldKeys = {}, {}
	if prevId ~= nil then
		for _, reply in ipairs(state.replies) do
			if Rules.IsRefusalKey(reply.key) and reply.orderId == prevId then
				held[#held + 1] = reply
				heldKeys[#heldKeys + 1] = reply.key
			end
		end
	end
	if not Rules.InsistKeeps(verdict, newKey, heldKeys) then
		DropRefusals(prevId)
		return nil
	end
	local kept = nil
	for _, reply in ipairs(held) do
		Log("- keep id=%d reply=%s why=same-refusal was=%d", newId, reply.key, reply.orderId)
		reply.orderId = newId
		if reply.key == newKey then
			kept = kept or reply
		end
	end
	return kept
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
			if reply.ping ~= nil then
				bot:ActionImmediate_Ping(reply.ping.x, reply.ping.y, true)
			end
			Log(
				"%s said id=%d kind=%s reply=%s%s%s",
				Short(bot),
				reply.orderId,
				reply.kind,
				reply.key,
				botId ~= reply.speakerId and (" for=" .. Short(MemberById(reply.speakerId))) or "",
				-- named=: the ping a busy line names ("Pushing mid, Roshan later", Rules.LaterPing).
				reply.named ~= nil and (" named=" .. reply.named) or ""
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
		if order.baseLoc ~= nil then
			extra = extra .. string.format(" out=%.0f", GetUnitToLocationDistance(entry.unit, order.baseLoc))
		end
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
		elseif entry.state == "obey" or entry.state == "queue" then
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
		burstReplied = order.burst ~= nil and order.burst.replied,
		nearest = order.nearest,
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
		local queuedReply =
			QueueReply(order.id, order.kind, reply.id, reply.key, order.from, nil, nil, { lane = reply.lane })
		if order.burst ~= nil then
			Rules.BurstSaid(order.burst, DotaTime())
			queuedReply.burst = order.burst
		end
		speaker = MemberById(reply.id)
		for _, item in ipairs(why == "moved" and moved or why == "noted" and { order.nearest } or defenders) do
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

-- A Tormentor order is over, and with it the Tormentor mode's own call (mode_assemble_with_humans_generic.lua keeps it
-- on the bots' handles): after a take or a look at an empty spot no new one before the next spawn (its kill time), else
-- not for RETRY_SECONDS.
local function EndTormentor(order, why)
	local torm, now = order.tormentor, DotaTime()
	for _, member in ipairs(Members(true)) do
		member.tormentor_state, member.tormentor_team_healthy = false, false
		if why == "taken" or why == "not-there" then
			member.tormentor_kill_time = now
			member.tormentor_taken_at = why == "taken" and now or member.tormentor_taken_at
		else
			member.tormentor_retry_at = math.max(member.tormentor_retry_at or 0, now + TormentorRules.RETRY_SECONDS)
			member.tormentor_retry_len = nil
		end
	end
	Log(
		"%s tormentor-end id=%d why=%s lane=%s most=%d hit=%.0f after=%.0f",
		Short(order.from),
		order.id,
		why,
		order.lane,
		torm.most or 0,
		(torm.hitAt or 0) - (torm.hitSince or torm.hitAt or 0),
		now - order.startedAt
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
	elseif order.tormentor ~= nil then
		EndTormentor(order, why)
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

-- A push order (the building's tier, the spot) that leads into the enemy base: at a tier 3 tower, a barracks or behind them.
local function PushesBase(kind, tier, loc)
	if kind ~= "push" then
		return false
	end
	if tier ~= nil then
		return tier >= 3
	end
	return (EnemyAncientDist(loc) or math.huge) <= Rules.BASE_RADIUS
end

-- A bot's mode in the base call-off's lines: the busy names, and the modes that are no request's business.
local function BaseModeName(mode)
	if mode == BOT_MODE_ATTACK then
		return "attack"
	elseif mode == BOT_MODE_RETREAT then
		return "retreat"
	elseif mode == BOT_MODE_EVASIVE_MANEUVERS then
		return "evasive"
	end
	return BUSY_MODE_NAMES[mode] or tostring(mode)
end

-- The seconds our bots stand in the enemy base once the walk out after the last ping there should be over, summed over the
-- bots (off.inside).
local function CountInside(off, now)
	local step = math.min(now - (off.tickAt or now), 1)
	off.tickAt = now
	if off.untilAt - now > Rules.BASE_OFF_SECONDS - Rules.BASE_WALK_SECONDS then
		return
	end
	for _, member in ipairs(Members(true)) do
		if member:IsAlive() and (EnemyAncientDist(member:GetLocation()) or math.huge) <= Rules.BASE_RADIUS then
			off.inside = (off.inside or 0) + step
			-- Who it was and in which mode, for the end line (who=).
			local name = Short(member)
			off.who = off.who or {}
			local seen = off.who[name]
			if seen == nil then
				seen = { secs = 0 }
				off.who[name] = seen
				off.whoOrder = off.whoOrder or {}
				off.whoOrder[#off.whoOrder + 1] = name
			end
			seen.secs = seen.secs + step
			seen.mode = BaseModeName(member:GetActiveMode())
		end
	end
end

-- The walk out of their base for the whole call-off (Rules.BaseOutStep): off.out[playerId] = { at = } while a bot walks
-- out; Orders.AssembleDesire / AssembleThink carry it out (BaseOutDesire). Bots in the danger ping's own back-off are
-- left to it. Logs base-out and base-out-end (on a change).
local function KeepBaseOut(off, now)
	off.out = off.out or {}
	for _, member in ipairs(Members(true)) do
		local id = member:GetPlayerID()
		local walk = off.out[id]
		local alive = member:IsAlive()
		local dist = alive and EnemyAncientDist(member:GetLocation()) or nil
		local danger = state.danger ~= nil and state.danger.bots[id] or nil
		local step, botState = nil, nil
		if not alive then
			step = walk ~= nil and "dead" or nil
		elseif danger ~= nil and (danger.state == "obey" or danger.state == "queue") then
			step = walk ~= nil and "back-off" or nil
		elseif walk ~= nil or (dist or math.huge) <= Rules.BASE_RADIUS then
			local orderEntry = state.order ~= nil and state.order.bots[id] or nil
			botState = BotState(member)
			local answer = Rules.Answer("danger", botState, false, IsChasing(member), false, true)
			step = Rules.BaseOutStep(walk ~= nil, dist, answer, orderEntry ~= nil and orderEntry.state == "obey")
		end
		if step == "go" and walk == nil then
			off.out[id] = { at = now }
			off.pulled = (off.pulled or 0) + 1
			Log(
				"%s base-out id=%d mode=%s des=%.2f dist=%.0f state=%s",
				Short(member),
				off.id or -1,
				BaseModeName(member:GetActiveMode()),
				member:GetActiveModeDesire() or -1,
				dist or -1,
				tostring(botState)
			)
		elseif walk ~= nil and step ~= "go" then
			off.out[id] = nil
			Log(
				"%s base-out-end id=%d why=%s held=%.1f dist=%.0f",
				Short(member),
				off.id or -1,
				tostring(step),
				now - walk.at,
				dist or -1
			)
		end
	end
end

-- What a human's danger ping calls off for the whole team: for how long, its name in the log, and whether the running
-- order is part of it (that order ends). For the Tormentor: its order, or the walk or the look into fog that a normal
-- ping there starts while it can't be up. Optional: tick(off, now), run every order tick, returns why the call-off is
-- over early (nil: it goes on); note(off): more fields for its end line.
local CALL_OFFS = {
	rosh = {
		seconds = Rules.ROSH_OFF_SECONDS,
		name = "rosh-off",
		covers = function(order)
			return order.kind == "rosh"
		end,
	},
	tormentor = {
		seconds = Rules.TORMENTOR_OFF_SECONDS,
		name = "tormentor-off",
		covers = function(order)
			return order.kind == "tormentor"
				or (order.kind == "move" or order.kind == "fog")
					and Rules.CallsTormentor(true, TormentorFacts(order.loc))
		end,
	},
	base = {
		seconds = Rules.BASE_OFF_SECONDS,
		name = "base-off",
		covers = function(order)
			return PushesBase(order.kind, order.buildingTier, order.loc)
		end,
		tick = function(off, now)
			CountInside(off, now)
			KeepBaseOut(off, now)
			local enemies = Fu.GetNumOfAliveHeroes(true)
			off.enemies = off.enemies or enemies
			return Rules.BaseDangerOver(enemies, off.enemies) and "enemies-dead" or nil
		end,
		note = function(off)
			local who = {}
			for _, name in ipairs(off.whoOrder or {}) do
				local seen = off.who[name]
				who[#who + 1] = string.format("%s:%.1f:%s", name, seen.secs, tostring(seen.mode))
			end
			return string.format(
				" inside=%.1f who=%s pulled=%d",
				off.inside or 0,
				#who > 0 and table.concat(who, ",") or "-",
				off.pulled or 0
			)
		end,
	},
}

local function CalledOff(what)
	local off = state.callOffs[what]
	return off ~= nil and DotaTime() < off.untilAt
end

-- mode_roshan_generic.lua: a human's danger ping at the pit called Roshan off (Rules.CallsRoshanOff), so nobody on the
-- team takes him for now (why=human-off). A new Roshan call by a human (Orders.Start) or the time ends it (KeepOrder);
-- `!stop` does not.
function Orders.RoshCalledOff()
	return CalledOff("rosh")
end

-- mode_assemble_with_humans_generic.lua: the same for the Tormentor (Rules.CallsTormentorOff). A human's new "go" ping
-- there ends it (StartPingOrder).
function Orders.TormentorCalledOff()
	return CalledOff("tormentor")
end

-- why: "timeout", "called" (a human calls it again; `human`), or what the call-off's own tick says (CALL_OFFS).
local function EndCallOff(what, why, tickBot, human)
	local off = state.callOffs[what]
	if off == nil then
		return
	end
	state.callOffs[what] = nil
	local rule = CALL_OFFS[what]
	Log(
		"%s %s-end why=%s by=%s held=%.0f%s",
		Short(tickBot),
		rule.name,
		why,
		Short(human or off.by),
		DotaTime() - off.at,
		rule.note ~= nil and rule.note(off) or ""
	)
end

-- The danger ping `order` was made by it: a running order for it ends and the call-off starts, or starts again.
local function CallOff(what, order, tickBot)
	local rule, now = CALL_OFFS[what], DotaTime()
	local renewed = CalledOff(what)
	local old = renewed and state.callOffs[what] or nil
	state.callOffs[what] = {
		by = order.from,
		at = old ~= nil and old.at or now,
		untilAt = now + rule.seconds,
		id = order.id,
		-- A renewed call-off keeps its walks out and its counts (the base's: KeepBaseOut, CountInside).
		out = old ~= nil and old.out or nil,
		inside = old ~= nil and old.inside or nil,
		who = old ~= nil and old.who or nil,
		whoOrder = old ~= nil and old.whoOrder or nil,
		pulled = old ~= nil and old.pulled or nil,
	}
	Log(
		"%s %s secs=%.0f by=%s id=%d renewed=%s",
		Short(tickBot),
		rule.name,
		rule.seconds,
		Short(order.from),
		order.id,
		renewed and "yes" or "no"
	)
	if state.order ~= nil and rule.covers(state.order) then
		EndOrder("danger-ping")
	end
end

-- The team agreed to an order, and then every bot left it before one of them did anything for it: one bot says why, as
-- for an order refused at once (Rules.LostReply; INSIST_SECONDS after the ping, so a repeated ping drops it; the team's
-- refusal limit). Game 253, 13:16: the human pinged Phantom Lancer at Dire's mid tower, four of them there; three bots were
-- picked (`verdict=go`), all three left in the same second (why=outnumbered), and nobody said a word. The check at the
-- ping counts every bot that could come, a bot on its way only who is near it (ChaseStopWhy).
-- Logs [SHy-PING] <hero|-> order-lost id= kind= tier= reply=<key>|none after= left=<bot>:<why>,...
local function SayLost(order)
	if order.obeyed or order.kind == "danger" or order.tormentor ~= nil then
		return
	end
	local left, names = {}, {}
	for id, entry in pairs(order.bots) do
		left[#left + 1] = { id = id, why = entry.left, hp = entry.leftHp }
	end
	table.sort(left, function(a, b)
		return a.id < b.id
	end)
	for _, bot in ipairs(left) do
		names[#names + 1] = Short(MemberById(bot.id)) .. ":" .. tostring(bot.why)
	end
	local reply = Rules.LostReply(left)
	if reply ~= nil and not Rules.RefusalAllowed(DotaTime(), state.refusalAt, reply.key) then
		reply = nil
	end
	local after = DotaTime() - order.startedAt
	if reply ~= nil then
		local delay = math.max(0, Rules.INSIST_SECONDS - after)
		QueueReply(order.id, order.kind, reply.id, reply.key, order.from, nil, delay)
	end
	Log(
		"%s order-lost id=%d kind=%s tier=%s reply=%s after=%.1f left=%s",
		Short(reply ~= nil and MemberById(reply.id) or nil),
		order.id,
		order.kind,
		tostring(order.tier),
		reply ~= nil and reply.key or "none",
		after,
		#names > 0 and table.concat(names, ",") or "-"
	)
end

local function LeaveOrder(order, entry, why)
	entry.state = "done"
	local unit = entry.unit
	entry.left, entry.leftHp = why, unit ~= nil and not unit:IsNull() and unit:IsAlive() and Fu.GetHP(unit) or 0
	LogDone(order, entry, why)
	for _, other in pairs(order.bots) do
		if other.state == "obey" or other.state == "queue" then
			return
		end
	end
	if state.order == order then
		state.order = nil
		SayLost(order)
	elseif state.danger == order then
		state.danger = nil
		DecideDangerReply(order, true)
		StartDangerWatch(order)
	end
end

-- Tells the team where the Tormentor goes (`wait`: the seconds until it is there, 0: it is there now), by chat and a
-- map ping there: the human went to the corner it was pinged at.
local function SayCorner(order, speakerId, wait)
	local key = wait > 0 and "tormentor-moves" or "tormentor-moved"
	local reply = QueueReply(order.id, order.kind, speakerId, key, order.from, wait, nil, { lane = order.lane })
	reply.ping = order.tormentor.spot
	Rules.BurstSaid(order.burst, DotaTime())
end

-- Another ping at the Tormentor while the team is on its way: the same order goes on, longer (and forced when it was
-- repeated), and nobody says its line again. False: no such order runs.
local function RenewTormentor(human, tier, count, tickBot)
	local order = state.order
	if order == nil or order.kind ~= "tormentor" then
		return false
	end
	order.tier = tier ~= "ask" and tier or order.tier
	order.count, order.from = count, human
	order.tormentor.hitSince = nil
	order.untilAt = math.max(order.untilAt, DotaTime() + Rules.TORMENTOR_SECONDS)
	Log("%s tormentor-renew id=%d tier=%s count=%d", Short(tickBot), order.id, order.tier, count)
	return true
end

-- The latest tormentor_retry_at on our bots (0: none): the Tormentor mode writes it on every bot when the team's call
-- gives up (a declined gather, a failed take: TormentorRules.EndTeamCall), EndTormentor when an order ends. Four field
-- reads per order tick.
local function TeamRetryAt()
	local latest = 0
	for _, member in ipairs(Members(true)) do
		latest = math.max(latest, member.tormentor_retry_at or 0)
	end
	return latest
end

-- A bot of a Tormentor order is back after low HP or a retreat (`why`): is the team still strong enough, read like a
-- new order (Orders.RecheckPower, the human-order-power read of #306/#587; in a build without it: yes)? The read skips
-- while one of ours hits the Tormentor (the take runs). Logs [SHy-PING] <hero> rejoin-power id= kind= after= ok= why=.
local function RejoinPower(order, tickBot, member, why)
	local recheck = Orders.RecheckPower
	if recheck == nil then
		return true
	end
	local okCall, ok, powerWhy = pcall(recheck, order, tickBot)
	if not okCall then
		Log("%s rejoin-power-error id=%d err=%s", Short(member), order.id, tostring(ok))
		return true
	end
	Log(
		"%s rejoin-power id=%d kind=%s after=%s ok=%s why=%s",
		Short(member),
		order.id,
		order.kind,
		tostring(why),
		ok == nil and "skip" or (ok and "yes" or "no"),
		tostring(powerWhy)
	)
	return ok ~= false
end

-- Keeps a Tormentor order up to date, every order tick: which corner (TormentorRules.Aim), who is there, whether to
-- start hitting it (Rules.TormentorStart), whether it is dead or not there (Rules.TormentorGone); a bot that could not
-- go joins once it can, and one that left for a while comes back. A single ping's order also ends when our base is
-- under siege or they outnumber us there.
local function KeepTormentor(order, tickBot)
	local now, torm = DotaTime(), order.tormentor
	-- The team's Tormentor call gave up during this order (a failed take, a declined gather: the Tormentor mode writes
	-- tormentor_retry_at on every bot, TeamRetryAt): the human's order ends with it. Live game 86ce16f, 33:20: the
	-- call gave up (failed-take, retry-after=90s), and the order still sent three healed bots from the fountain back
	-- toward the Tormentor while our top T2 fell. The first tick only reads where it stands (EndTormentor of an order
	-- before it writes it too).
	local retryAt = TeamRetryAt()
	order.retryAtStart = order.retryAtStart or retryAt
	if retryAt > order.retryAtStart then
		Log("%s tormentor-gave-up id=%d retryIn=%.0f", Short(tickBot), order.id, retryAt - now)
		return EndOrder("gave-up")
	end
	local half, left = TormentorRules.Half(now), TormentorRules.CornerLeft(now)
	local read = ReadTormentor(torm)
	torm.most = math.max(torm.most or 0, read.here)
	torm.unit, torm.seen = read.unit, torm.seen or read.unit ~= nil
	if read.unit ~= nil and read.hitting then
		torm.hitSince, torm.hitAt = torm.hitSince or now, now
		order.untilAt = math.min(math.max(order.untilAt, now + 10), torm.hitSince + Rules.TORMENTOR_HIT_SECONDS)
	end
	local hitting = torm.hitAt ~= nil and now - torm.hitAt <= Rules.TORMENTOR_LOST
	-- It is in this corner: we see it (whatever the clock says), or by the clock.
	local isHere = read.unit ~= nil or torm.half == half
	if read.unit == nil and read.looks and isHere and IsLocationVisible(torm.spot) then
		torm.lookSince = torm.lookSince or now
		local why = Rules.TormentorGone(now - torm.lookSince, hitting, TormentorRules.HALF_SECONDS - left)
		if why == "not-there" then
			QueueReply(order.id, order.kind, tickBot:GetPlayerID(), "no-tormentor", order.from)
		end
		if why ~= nil then
			return EndOrder(why)
		end
	else
		torm.lookSince = nil
	end
	local stays = hitting or (read.unit ~= nil and torm.half ~= half)
	local aim = TormentorRules.Aim(torm.half, now, read.here, stays)
	if aim ~= torm.half then
		local wait = aim ~= half and left or 0
		order.tormentor = TormentorCorner(aim)
		order.tormentor.most = torm.most
		order.lane, order.loc = order.tormentor.lane, order.tormentor.wait
		order.untilAt = math.max(order.untilAt, now + Rules.TormentorSeconds(wait))
		Log("%s tormentor-corner id=%d to=%s in=%.0f", Short(tickBot), order.id, order.lane, wait)
		return SayCorner(order, tickBot:GetPlayerID(), wait)
	end
	-- Who comes, and who looks: the bot nearest its spot goes near it until somebody sees it.
	local coming, scoutDist = 0, math.huge
	-- The rejoin power check, read at most once per tick (nil: not read yet).
	local powerOk = nil
	torm.scout = nil
	for _, member in ipairs(Members(true)) do
		local id = member:GetPlayerID()
		local entry = order.bots[id]
		if entry == nil then
			entry = { state = "queue", unit = member, why = "not-asked" }
			order.bots[id] = entry
		end
		if entry.state == "queue" then
			local joins = false
			if order.tier ~= "ask" then
				joins = Rules.ForceRejoin(entry.why, ForceFacts(member))
			elseif entry.why ~= "retreat" or now - entry.leftAt >= Rules.TORMENTOR_RETREAT_GAP then
				joins = Rules.Answer("tormentor", BotState(member, nil, true)) == "obey"
					and (entry.why ~= "low-hp" or Fu.GetHP(member) >= Rules.FORCE_REJOIN_HP)
			end
			-- Back after low HP or a retreat: the power check again, as for a new order (RejoinPower). Too weak: the
			-- order ends.
			if joins and (entry.why == "low-hp" or entry.why == "retreat") then
				if powerOk == nil then
					powerOk = RejoinPower(order, tickBot, member, entry.why)
				end
				if powerOk == false then
					local key = "too-weak-tormentor"
					if Rules.RefusalAllowed(now, state.refusalAt, key) then
						QueueReply(order.id, order.kind, tickBot:GetPlayerID(), key, order.from)
					end
					return EndOrder("too-weak")
				end
			end
			if joins then
				entry.state, entry.logged, entry.after = "obey", false, entry.why
			end
		end
		if entry.state == "obey" and member:IsAlive() then
			if not AtTormentor(member, torm) then
				coming = coming + 1
			elseif isHere and not torm.seen then
				local dist = GetUnitToLocationDistance(member, torm.spot)
				if dist < scoutDist then
					torm.scout, scoutDist = id, dist
				end
			end
		end
	end
	if order.tier == "ask" then
		local why, push = nil, nil
		if BaseSiegeAwayFrom(torm.wait) then
			why = "base-under-attack"
		elseif torm.hitSince == nil and torm.start == nil then
			-- A real push on our buildings that starts during the walk (before anyone hits it) ends the request, with
			-- the ping's reply ("Defend mid first", Rules.DefendFirst; maintainer, 2026-12-30).
			push = DefendFirstRead()
			why = push ~= nil and "defend-first" or nil
		end
		if why == nil and #(Fu.GetLastSeenEnemiesNearLoc(torm.spot, 1600) or {}) > read.here + coming then
			why = "outnumbered"
		end
		if why ~= nil then
			if push ~= nil then
				LogDefendFirst(tickBot, order.id, order.kind, push, "walk")
			end
			if Rules.RefusalAllowed(now, state.refusalAt, why) then
				local fill = push ~= nil and { lane = push.lane } or nil
				QueueReply(order.id, order.kind, tickBot:GetPlayerID(), why, order.from, nil, nil, fill)
			end
			return EndOrder(why)
		end
	end
	torm.threeSince = read.here >= Rules.TORMENTOR_MIN and (torm.threeSince or now) or nil
	torm.fourSince = read.here >= 4 and (torm.fourSince or now) or nil
	if read.here < 2 then
		torm.start = nil
	elseif torm.start == nil and isHere then
		torm.start = Rules.TormentorStart({
			here = read.here,
			cores = read.cores,
			coming = coming,
			three = torm.threeSince ~= nil and now - torm.threeSince or 0,
			four = torm.fourSince ~= nil and now - torm.fourSince or 0,
			humanHits = read.humanHits,
		})
		if torm.start ~= nil then
			Log(
				"%s tormentor-start id=%d why=%s here=%d cores=%d coming=%d after=%.0f",
				Short(tickBot),
				order.id,
				torm.start,
				read.here,
				read.cores,
				coming,
				now - order.startedAt
			)
		end
	end
end

-- Nobody can go: which bot says why (Rules.PickRefuser), from Rules.PickResponders' decisions: the nearest bot with a
-- reason it can name (dead bots: the first one back first), its active mode included, else "Too far". A bot busy with
-- something says what (game 078: "Going Roshan" for a Roshan gather; 2026-12-27: "Farming", "Fighting", ...), with its
-- lane for a push or defend (Rules.BusyKey).
local function NearestRefuser(decisions, unitById)
	local list = {}
	for _, d in ipairs(decisions) do
		local unit = unitById[d.id]
		if unit ~= nil then
			list[#list + 1] = { d = d, unit = unit, respawn = d.dist == math.huge and unit:GetRespawnTime() or 0 }
		end
	end
	table.sort(list, function(a, b)
		if a.d.dist ~= b.d.dist then
			return a.d.dist < b.d.dist
		end
		if a.respawn ~= b.respawn then
			return a.respawn < b.respawn
		end
		return a.d.id < b.d.id
	end)
	local refusers = {}
	for _, item in ipairs(list) do
		local d = item.d
		local lane = type(d.state) == "string" and d.state:match("^busy:%a+%-(%a+)$") or nil
		if lane == nil and d.mode ~= nil and Rules.BusyKey(d.state) == "busy" then
			-- Its line names its active mode (Rules.RefuserKey): "Pushing mid" takes the mode's lane.
			lane = tostring(d.mode):match("^%a+%-(%a+)$")
		end
		refusers[#refusers + 1] = {
			id = d.id,
			key = Rules.RefuserKey(d.state, d.answer, d.mode),
			seconds = d.state == "dead" and item.unit:GetRespawnTime() or nil,
			lane = LANE_OF[lane or ""] ~= nil and lane or nil,
		}
	end
	return Rules.PickRefuser(refusers)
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

-- Starts an order. `found`: what Orders.ReadSpot found (target, buildings, camp), or the chat command's target.
-- `tier`: "ask" (default) / "force-near" / "force-all"; `count`: pings in a row (1 for a chat command); `acked`:
-- bots that already said their line for this ping chain (they don't say it again; order.acked starts as a copy and
-- NoteObey adds each bot that says it).
function Orders.Start(kind, via, human, loc, found, tickBot, tier, count, acked)
	tier = kind == "danger" and "ask" or (tier or "ask")
	state.nextId = state.nextId + 1
	-- A human calls Roshan again (a normal ping on the pit, a click on him, `!rosh`): that ends a call-off, also when the
	-- checks below refuse this call.
	if kind == "rosh" then
		EndCallOff("rosh", "called", tickBot, human)
	end
	-- A danger ping that calls the siege of their base off: the Ancient's spot (every bot in there is asked, below).
	local enemyAncient = GetAncient(GetOpposingTeam())
	local baseLoc = found.baseOff and enemyAncient ~= nil and enemyAncient:GetLocation() or nil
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
	-- Our lane front within 1600 of the pinged building: a push on it. Without it a tier 2+ building reads as "push that
	-- lane" (Rules.IsLanePush, push-lane below).
	local ourCreepsNear, front, frontDist = false, nil, nil
	if kind == "push" and lane ~= nil and building ~= nil then
		front = GetLaneFrontLocation(GetTeam(), LANE_OF[lane], 0)
		frontDist = front ~= nil and GetUnitToLocationDistance(building, front) or nil
		ourCreepsNear = frontDist ~= nil and frontDist <= 1600
	end
	-- A lane push is fought at our lane front, so the enemies (and the human) are counted there, not at the far building.
	local factsLoc = loc
	if front ~= nil and Rules.IsLanePush(kind, tier, { tier = buildingTier, ourCreepsNear = ourCreepsNear }) then
		factsLoc = front
	end
	-- A new push order into their base ends the call-off of its siege, as a Roshan call does above.
	if PushesBase(kind, buildingTier, loc) then
		EndCallOff("base", "called", tickBot, human)
	end
	local facts = {
		now = DotaTime(),
		aliveAllies = aliveAllies,
		enemiesNear = #(Fu.GetLastSeenEnemiesNearLoc(factsLoc, 1600) or {}),
		humanNear = human ~= nil and human:IsAlive() and GetUnitToLocationDistance(human, factsLoc) <= 2500,
		baseUnderAttack = kind ~= "defend" and BaseSiegeAwayFrom(factsLoc),
		tier = buildingTier,
		ourCreepsNear = ourCreepsNear,
	}
	-- A single Roshan or Tormentor ping while our buildings are under a real push: "Defend mid first" (Rules.DefendFirst).
	if tier == "ask" and Rules.DEFEND_FIRST_KINDS[kind] then
		facts.defendFirst = DefendFirstRead()
	end
	if kind == "rosh" then
		-- Refuse only while Roshan is surely dead: between 8 and 11 minutes he may be up (Rules.RoshanSurelyDead).
		facts.roshanAlive = not Rules.RoshanSurelyDead(Fu.GetRoshanKillTime(), DotaTime(), Fu.IsModeTurbo())
		if Orders.RoshBeatsPush() then
			Rules.FreePushers(cands)
		end
	end
	local need = Rules.Need(kind, facts)
	-- A request about an enemy hero at our tower: its defenders may answer (Rules.DefendsThere).
	local defended = tier == "ask" and Rules.DEFENDER_KINDS[kind] and DefendedLanes(loc) or nil
	local defendLaneById, ownPushById = {}, {}
	for _, cand in ipairs(cands) do
		defendLaneById[cand.id] = Rules.DefendsThere(kind, cand, defended) and cand.defendLane or nil
		-- Pushing the ordered lane already when pinged: a request keeps its own push desire (Orders.PushDesire).
		ownPushById[cand.id] = kind == "push" and lane ~= nil and cand.pushLane == lane or nil
	end
	local obey, queue, ignore, decisions = Rules.PickResponders(
		kind,
		cands,
		need,
		{ lane = lane, now = DotaTime(), tier = tier, defended = defended, baseOff = baseLoc ~= nil }
	)
	facts.available = Rules.Available(decisions)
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
		untilAt = DotaTime() + (baseLoc ~= nil and Rules.BASE_OFF_SECONDS or Rules.OrderSeconds(kind, tier, maxEta)),
		defended = defended,
		baseLoc = baseLoc,
		tormentor = found.tormentor,
		-- A far building read as the push of its lane (Rules.IsLanePush): "Pushing bot lane" (AckLine).
		lanePush = why == "lane-push" and verdict ~= "refuse",
		bots = {},
	}
	if order.lanePush then
		Log(
			"%s push-lane why=far-building id=%d target=%s tier=%s lane=%s front=%.0f enemies=%d responders=%s queued=%s",
			Short(tickBot),
			order.id,
			building ~= nil and (string.gsub(building:GetUnitName(), "npc_dota_", "")) or "-",
			tostring(buildingTier or "-"),
			tostring(lane or "-"),
			frontDist or -1,
			facts.enemiesNear,
			NamesOf(obey),
			NamesOf(queue)
		)
	end
	-- The Tormentor: how long until it is in the corner the team goes to.
	local tormentorWait = 0
	if order.tormentor ~= nil then
		if order.tormentor.half ~= TormentorRules.Half(DotaTime()) then
			tormentorWait = TormentorRules.CornerLeft(DotaTime())
		end
		order.untilAt = DotaTime() + Rules.TormentorSeconds(tormentorWait)
	end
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
		-- The nearest living bot says "Noted" when the ping moves nobody and no defender answers (Rules.DangerReply).
		for _, d in ipairs(decisions) do
			if d.dist ~= math.huge and (order.nearest == nil or d.dist < order.nearest.dist) then
				order.nearest = { id = d.id, dist = d.dist }
			end
		end
		for _, d in ipairs(decisions) do
			if d.answer == "ignore" and Rules.IsDefendState(d.state) then
				order.defenders[#order.defenders + 1] = { id = d.id, dist = d.dist, state = d.state }
			end
		end
	end
	for _, id in ipairs(obey) do
		order.bots[id] = {
			state = "obey",
			unit = unitById[id],
			was = stateById[id],
			dist = distById[id],
			defendLane = defendLaneById[id],
			ownPush = ownPushById[id],
			untilAt = baseLoc ~= nil and DotaTime() + Rules.BASE_WALK_SECONDS or nil,
		}
	end
	for _, id in ipairs(queue) do
		order.bots[id] = {
			state = "queue",
			unit = unitById[id],
			why = queueWhy[id],
			was = stateById[id],
			dist = distById[id],
		}
	end
	-- Replies (Rules.ReplyPlan; maintainer, 2026-12-28: "yes please respond any ping whether it is rejected, queued, or
	-- followed up"): one line per ping burst (Rules.PingBurst), said on this tick: the first bot that goes says what it
	-- does ("Pushing bot", Rules.AckKey; the others at their first obey, NoteObey), a queued bot why it waits ("Wait a
	-- sec, after this fight"), or one bot why nobody goes. A danger ping answers later (DecideDangerReply).
	local refuser = nil
	if verdict == "refuse" and why == "nobody-free" and kind ~= "danger" then
		refuser = NearestRefuser(decisions, unitById)
	end
	-- A repeated ping forced this order (StartPingOrder, found.insistOf): the earlier ping's reason, not said yet, stays
	-- when this one is refused for the same reason, else it is dropped (KeepOrDropRefusals). Before the burst: a dropped
	-- line opens its burst again.
	local keptRefusal = nil
	if found.insistOf ~= nil then
		local newKey = verdict == "refuse" and Rules.RefusalKey(why, refuser) or nil
		keptRefusal = KeepOrDropRefusals(found.insistOf.id, order.id, verdict, newKey)
	end
	local burst = nil
	if via == "ping" or via == "insist" then
		burst = Rules.PingBurst(state.burst, DotaTime())
		state.burst = burst
	end
	order.burst = burst
	local replyKey, replies = "none", {}
	local tickId = tickBot ~= nil and tickBot:GetPlayerID() or nil
	local ackKey, ackFill = AckLine(order)
	local ack = nil
	if verdict == "go" and kind ~= "danger" and tormentorWait == 0 and obey[1] ~= nil and not order.acked[obey[1]] then
		ack = { id = obey[1], key = ackKey }
	end
	local queued = {}
	for _, id in ipairs(queue) do
		local unit = unitById[id]
		local dead = queueWhy[id] == "dead" and unit ~= nil and not unit:IsNull()
		queued[#queued + 1] = { id = id, why = queueWhy[id], seconds = dead and unit:GetRespawnTime() or nil }
	end
	local plan, quiet = {}, "same-refusal"
	if keptRefusal ~= nil then
		-- The kept line is this ping's answer: its burst has its line.
		if burst ~= nil then
			Rules.BurstSaid(burst, keptRefusal.at)
			keptRefusal.burst = burst
		end
		replyKey = keptRefusal.key
		replies[1] = Short(MemberById(keptRefusal.speakerId)) .. ":" .. keptRefusal.key .. "(kept)"
	else
		plan, quiet = Rules.ReplyPlan(kind, verdict, why, refuser, {
			now = DotaTime(),
			lastRefusalAt = state.refusalAt,
			queued = queued,
			ack = ack,
			burstReplied = burst ~= nil and burst.replied,
			whyLane = why == "defend-first" and facts.defendFirst ~= nil and facts.defendFirst.lane or nil,
		})
	end
	for _, line in ipairs(plan) do
		local speakerId = line.id or tickId
		-- A busy bot's "Pushing <lane>" names its own lane, not the order's.
		local fill = line.lane ~= nil and { lane = line.lane, target = ackFill.target } or ackFill
		-- A busy line that refuses another kind of ping names it: "Pushing mid, Roshan later" (Rules.LaterPing).
		local named = Rules.LaterPing(kind, line.key, ackFill.target ~= nil)
		if named ~= nil then
			fill = { lane = fill.lane, target = fill.target, ping = named, olane = order.lane }
		end
		local reply = QueueReply(order.id, kind, speakerId, line.key, human, line.seconds, line.delay, fill)
		reply.named = named
		if ack ~= nil and line.id == ack.id and line.key == ack.key then
			order.acked[ack.id] = true
		end
		if burst ~= nil then
			Rules.BurstSaid(burst, DotaTime() + (line.delay or 0))
			reply.burst = burst
		end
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
	elseif kind == "tormentor" then
		extra = string.format(" in=%.0f", tormentorWait)
	end
	if quiet ~= nil then
		-- Why a ping that had a line says nothing: its burst spoke already, or the same line was just said.
		extra = extra .. " quiet=" .. quiet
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
	if why == "defend-first" and facts.defendFirst ~= nil then
		LogDefendFirst(tickBot, order.id, kind, facts.defendFirst, "ping")
	end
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
	-- A danger ping runs beside the current order (only for the bots near it); a refused request leaves the current
	-- order running; an accepted one replaces it.
	if kind == "danger" then
		if #obey + #queue > 0 then
			Finish("danger", "replaced")
			state.danger = order
		else
			-- It moves nobody: a tower defender near the spot may say its busy line now (DecideDangerReply).
			DecideDangerReply(order, true)
		end
	elseif verdict ~= "refuse" then
		EndOrder("replaced")
		state.order = order
		-- It is about to move: one bot says where the team goes instead of its "Going Tormentor" line.
		if tormentorWait > 0 then
			local speakerId = obey[1] or tickId
			order.acked[speakerId] = true
			SayCorner(order, speakerId, tormentorWait)
		end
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
		local hadOrder, order = state.order ~= nil or state.danger ~= nil, state.order
		EndOrder("cancelled")
		-- The Tormentor mode has a call of its own: `!stop` keeps it quiet too, as an X-ping there does.
		if order ~= nil and order.kind == "tormentor" then
			CallOff("tormentor", order, tickBot)
		end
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
	-- A chat command is FORCE NEAR; with "all" (`!push top all`) FORCE ALL (maintainer, 2026-11-23); `!rosh` always
	-- FORCE NEAR (Rules.ChatTier, 2026-12-27).
	if chat.all and chat.kind == "rosh" then
		Log("%s rosh-all tier=%s", Short(human), Rules.ChatTier(chat))
	end
	Orders.Start(chat.kind, "chat", human, loc, found, tickBot, Rules.ChatTier(chat), 1)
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

-- One line per non-normal ping: how it was read and from which distances, so that Rules.DIRECT_CLICK_RADIUS, and
-- Rules.HERO_RADIUS for such a ping, can be tuned from the logs.
local function LogXPing(human, kind, facts, found)
	local function Num(dist)
		return dist ~= nil and string.format("%.0f", dist) or "-"
	end
	local building, buildingDist = found.enemyBuilding, facts.enemyBuildingDist
	local isAncient = facts.enemyIsAncient
	if found.ourBuilding ~= nil and (building == nil or facts.ourBuildingDist < buildingDist) then
		building, buildingDist, isAncient = found.ourBuilding, facts.ourBuildingDist, facts.ourIsAncient
	end
	local buildingName = "-"
	if building ~= nil then
		buildingName = string.gsub(building:GetUnitName(), "npc_dota_", "")
	end
	-- clickR=: the click radius of that building (Rules.BuildingClickRadius), "-" with no building near.
	Log(
		"%s x-ping kind=%s roshDist=%s roshSeen=%s pitDist=%s building=%s buildingDist=%s clickR=%s campDist=%s heroDist=%s tormDist=%s tormSeen=%s ancientDist=%s",
		Short(human),
		kind,
		Num(facts.roshanDist),
		facts.roshanDist ~= nil and "yes" or "no",
		Num(facts.pitDist),
		buildingName,
		Num(buildingDist),
		building ~= nil and tostring(Rules.BuildingClickRadius(isAncient)) or "-",
		Num(facts.campDist),
		Num(facts.heroDist),
		Num(facts.tormentorDist),
		facts.tormentorVisible and "yes" or "no",
		Num(facts.enemyAncientDist)
	)
end

local function StartPingOrder(human, ping, tickBot)
	local loc = ping.location
	local facts, found = Orders.ReadSpot(loc, ping.normal_ping)
	local kind = Rules.Classify(facts)
	-- A building was clicked, not the enemy hero farther off (Rules.Classify): the order is not about him.
	if facts.enemyHero and kind ~= "focus" and kind ~= "gank" then
		found.target, found.targetId = nil, nil
	end
	if not ping.normal_ping then
		LogXPing(human, kind, facts, found)
	end
	-- A human's "go" for the Tormentor ends its call-off.
	if Rules.CallsTormentor(ping.normal_ping, facts.tormentorDist, facts.tormentorWaitDist, facts.tormentorVisible) then
		EndCallOff("tormentor", "called", tickBot, human)
	end
	-- Where the team goes: the corner it is in, or the next one when it moves there soon.
	if kind == "tormentor" then
		local here = ReadTormentor(TormentorCorner(TormentorRules.Half(DotaTime()))).here
		found.tormentor = TormentorCorner(TormentorRules.Aim(nil, DotaTime(), here, false))
		found.lane = found.tormentor.lane
	end
	local targetKey = nil
	if kind == "tormentor" then
		targetKey = "tormentor"
	elseif found.target ~= nil then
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
		-- The order is forced now: a reason not said yet is dropped (Orders.Start, once it knows the verdict: the same
		-- reason again keeps it, KeepOrDropRefusals), and the bots that already said their line for this chain don't say
		-- it again. A danger ping is never forced, so it drops nothing (a defender's busy line stays the chain's one
		-- reply).
		if kind ~= "danger" then
			found.insistOf = { id = prev.orderId }
		end
		acked = prev.acked
	end
	local via = current.count >= 2 and "insist" or "ping"
	found.baseOff = Rules.CallsBaseOff(kind, facts.enemyAncientDist)
	local order, verdict = state.order, "go"
	if kind ~= "tormentor" or not RenewTormentor(human, tier, current.count, tickBot) then
		local orderLoc = found.tormentor ~= nil and found.tormentor.wait or loc
		local why
		order, verdict, why = Orders.Start(kind, via, human, orderLoc, found, tickBot, tier, current.count, acked)
		Orders.NoteRefusal(ping, verdict, why, order ~= nil and order.id or nil)
	elseif found.insistOf ~= nil then
		-- The running Tormentor order goes on, forced: the earlier reason is dropped.
		DropRefusals(found.insistOf.id)
	end
	if found.baseOff then
		CallOff("base", order, tickBot)
	end
	if Rules.CallsRoshanOff(kind, facts.pitDist, facts.roshanDist) then
		CallOff("rosh", order, tickBot)
	end
	if Rules.CallsTormentorOff(kind, facts.tormentorDist, facts.tormentorWaitDist) then
		CallOff("tormentor", order, tickBot)
	end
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
	current.orderId = order ~= nil and order.id or nil
	state.prevPing = current
end

-- A danger ping in the enemy base asked the bots fighting there too (Rules.Answer leaveBase): each walks out once its fight
-- is over or lost, as long as the call-off runs.
local function KeepBaseQueue(now)
	local order = state.danger
	if order == nil or order.baseLoc == nil then
		return
	end
	for _, entry in pairs(order.bots) do
		if entry.state == "queue" then
			local unit = entry.unit
			local botState = BotState(unit)
			local answer = Rules.Answer("danger", botState, false, unit:IsAlive() and IsChasing(unit), false, true)
			if answer == "obey" and GetUnitToLocationDistance(unit, order.baseLoc) < Rules.BASE_OUT then
				entry.state, entry.after = "obey", "in-fight"
				entry.untilAt = now + Rules.BASE_WALK_SECONDS
			elseif answer ~= "queue" then
				LeaveOrder(order, entry, answer == "obey" and "safe" or botState)
				if state.danger ~= order then
					return
				end
			end
		end
	end
end

-- Keeps the current order up to date: ends it when it is done, lets queued bots go after their fight. Also ends the
-- danger back-off and the call-offs when their time is up (they run without an order too).
local function KeepOrder(tickBot)
	local now = DotaTime()
	WatchDanger(now)
	for what, off in pairs(state.callOffs) do
		local tick = CALL_OFFS[what].tick
		local over = now >= off.untilAt and "timeout" or (tick ~= nil and tick(off, now)) or nil
		if over ~= nil then
			EndCallOff(what, over, tickBot)
		end
	end
	-- The danger ping's one reply, once the bots that back off have moved (or at the timeout).
	if state.danger ~= nil then
		DecideDangerReply(state.danger, now > state.danger.untilAt)
	end
	if state.danger ~= nil and now > state.danger.untilAt then
		Finish("danger", "timeout")
	end
	KeepBaseQueue(now)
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
	if order.tormentor ~= nil then
		return KeepTormentor(order, tickBot)
	end
	if order.kind == "push" and order.building ~= nil and (order.building:IsNull() or not order.building:IsAlive()) then
		return EndOrder("building-dead")
	end
	if order.kind == "rosh" and Rules.RoshanSurelyDead(Fu.GetRoshanKillTime(), DotaTime(), Fu.IsModeTurbo()) then
		return EndOrder("roshan-dead")
	end
	-- A Roshan request ends when a real push on our buildings starts during the walk, as the Tormentor's does
	-- (KeepTormentor): once one of its bots has hit Roshan (read every tick, kept) the take runs and stays.
	if order.kind == "rosh" and order.tier == "ask" and not order.roshHit then
		for _, entry in pairs(order.bots) do
			local unit = entry.unit
			if entry.state == "obey" and unit ~= nil and not unit:IsNull() and unit:IsAlive() then
				local target = unit:GetAttackTarget()
				if target ~= nil and not target:IsNull() and target:GetUnitName() == "npc_dota_roshan" then
					order.roshHit = true
				end
			end
		end
		local push = not order.roshHit and DefendFirstRead() or nil
		if push ~= nil then
			LogDefendFirst(tickBot, order.id, order.kind, push, "walk")
			if Rules.RefusalAllowed(now, state.refusalAt, "defend-first") then
				QueueReply(order.id, order.kind, tickBot:GetPlayerID(), "defend-first", order.from, nil, nil, {
					lane = push.lane,
				})
			end
			EndOrder("defend-first")
			-- The take drops with it, like the Roshan mode's own drops: the team holds its Roshan calls for 30 s, which
			-- also ends a commit made at the pit (nobody hits him yet), so the bots in the Roshan mode do not carry the
			-- take on as the team's own call. A new human order still goes (the mode answers it before the hold).
			local okDrop, dropErr = pcall(function()
				require(GetScriptDirectory() .. "/lib/systems/roshan_window").NoteTeamDrop(
					GetTeam(),
					"defend-first",
					Short(order.from),
					30
				)
			end)
			if not okDrop then
				Log("%s defend-first-drop-error err=%s", Short(tickBot), tostring(dropErr))
			end
			return
		end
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
				local lane = DefendLaneOf(entry.unit)
				local defends = Rules.DefendsThere(order.kind, { defendLane = lane }, order.defended)
				if botState == "ok" or (defends and Rules.IsDefendState(botState)) then
					join = true
					entry.defendLane = defends and lane or nil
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
	KeepOrder(bot)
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
-- the bot is DANGER_SAFE away, dies, retreats (the retreat mode moves it away anyway) or defends a tower. A ping in the
-- enemy base (order.baseLoc): when it is also out of that base (BASE_OUT), or after BASE_WALK_SECONDS.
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
	if IsLeaving(bot) then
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
	local inBase = order.baseLoc ~= nil and GetUnitToLocationDistance(bot, order.baseLoc) < Rules.BASE_OUT
	if not inBase and GetUnitToLocationDistance(bot, order.loc) >= Rules.DANGER_SAFE then
		LeaveOrder(order, entry, "safe")
		return nil
	end
	if entry.untilAt ~= nil and DotaTime() > entry.untilAt then
		LeaveOrder(order, entry, "timeout")
		return nil
	end
	return order, entry
end

-- Is this bot answering the current order (its entry obeys)? The order, else nil. A read only: unlike Orders.ForBot it
-- never queues or ends the bot's part, so other systems (the farm TP, #684) may ask it.
function Orders.Responding(bot)
	if EntryOf(state.order, bot) ~= nil then
		return state.order
	end
	return nil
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
	-- retreat does not end its part (its own desire decides which mode runs meanwhile). A bot called to the Tormentor
	-- queues too, also under a request and when it retreats (KeepTormentor).
	if order.tier ~= "ask" or order.tormentor ~= nil then
		local why = nil
		if not bot:IsAlive() then
			why = "dead"
		elseif Fu.GetHP(bot) < (order.tier == "ask" and Orders.LEAVE_HP or Rules.FORCE_MIN_HP) then
			why = "low-hp"
		elseif order.tier == "ask" and IsLeaving(bot) then
			why = "retreat"
		end
		if why ~= nil then
			entry.state, entry.why, entry.leftAt = "queue", why, DotaTime()
			Log("%s queue id=%d kind=%s tier=%s why=%s", Short(bot), order.id, order.kind, order.tier, why)
			-- It stopped its walk for more enemy heroes than ours just before (TravelFar): it met them, and the order
			-- ends for the team (Rules.MetEnemy), so nobody walks out of the fountain toward them again.
			if Rules.MetEnemy(why, entry.walkHoldAt, DotaTime()) then
				Log(
					"%s met-enemy id=%d kind=%s tier=%s why=%s held=%.1f",
					Short(bot),
					order.id,
					order.kind,
					order.tier,
					why,
					DotaTime() - entry.walkHoldAt
				)
				EndOrder("met-enemy")
			end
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
	if IsLeaving(bot) then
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
	order.obeyed = true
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
		"%s obey id=%d kind=%s via=%s tier=%s mode=%d dist=%.0f ack=%s%s%s",
		Short(bot),
		order.id,
		order.kind,
		order.via,
		tostring(order.tier),
		bot:GetActiveMode(),
		GetUnitToLocationDistance(bot, order.loc),
		ack and "yes" or "no",
		entry.defendLane ~= nil and (" defends=" .. entry.defendLane) or "",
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

-- The order's desire for this bot before a dodge (Rules.OrderDesire): a request 0.75, a forced order 0.97, fading
-- with HP and kept under a strong retreat. A danger back-off: Rules.DangerDesire.
local function BaseDesire(bot, order)
	return Rules.OrderDesire(order ~= nil and order.tier or "ask", Fu.GetHP(bot), RetreatDesireNow(bot))
end

-- The order's desire for this bot: BaseDesire, under a running dodge (YieldToDodge). `entry`: given by the assemble mode; a
-- defender's order reads at least what its defend mode read last (Rules.DefenderDesire).
local function Desire(bot, order, entry)
	local desire = BaseDesire(bot, order)
	if entry ~= nil and entry.defendLane ~= nil then
		desire = Rules.DefenderDesire(desire, entry.defendDesire)
	end
	return YieldToDodge(bot, order, desire)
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

-- This bot's walk out of their base while its siege is called off (KeepBaseOut), else nil.
local function BaseOutFor(bot)
	local off = state.callOffs.base
	if off == nil or off.out == nil or DotaTime() >= off.untilAt then
		return nil
	end
	return off.out[bot:GetPlayerID()]
end

-- The walk out's desire: the danger back-off's (Rules.DangerDesire), outbidding a chase, farm or Roshan mode that holds
-- the bot (Rules.DangerLatch, kept on the walk).
local function BaseOutDesire(bot, walk)
	local mode = bot:GetActiveMode()
	local name = mode == BOT_MODE_ATTACK and "attack" or BUSY_MODE_NAMES[mode]
	walk.outbid = Rules.DangerLatch(walk.outbid, name, bot:GetActiveModeDesire())
	return Rules.DangerDesire(RetreatDesireNow(bot), walk.outbid)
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
	local baseOut = BaseOutFor(bot)
	if baseOut ~= nil then
		return BaseOutDesire(bot, baseOut) - 0.01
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
	-- The second value, keepOwn: does the bot keep its own push desire when that is higher? Under a request, for a
	-- bot that pushed that lane when it was pinged (entry.ownPush, Orders.Start) and is in that lane's push mode now;
	-- a bot the order brought there reads the order as before. A request does not lower a push the bot is in (game
	-- 276, t=2799: the team pushed mid at 0.90, `advantage-push`, and a request reads ASK_DESIRE 0.75); the order is
	-- the floor then (Orders.NoteOwnPush logs it).
	local pushing = bot:GetActiveMode() == PUSH_MODE[lane]
	if pushing then
		NoteObey(bot, order, entry)
	end
	return Desire(bot, order), pushing and order.tier == "ask" and entry.ownPush == true
end

-- Push.GetPushDesire, under a request the bot keeps its own push for (Orders.PushDesire keepOwn): logs once per order
-- and bot which desire it pushes with: [SHy-PING] <hero> push-own id= lane= own= order= use=own|order.
function Orders.NoteOwnPush(bot, lane, own, orderDesire)
	local order, entry = Orders.ForBot(bot)
	if order == nil or entry == nil or entry.ownPushLogged then
		return
	end
	entry.ownPushLogged = true
	Log(
		"%s push-own id=%d lane=%s own=%.2f order=%.2f use=%s",
		Short(bot),
		order.id,
		tostring(LANE_NAME[lane] or lane),
		own or -1,
		orderDesire or -1,
		(own or 0) > (orderDesire or 0) and "own" or "order"
	)
end

-- Push.GetPushDesire: a human's danger ping called the siege of the enemy base off (Rules.CallsBaseOff) and `lane` leads
-- into it (its tier 1 and tier 2 towers are down), so nobody pushes it for now. A human's new push order there (Orders.Start)
-- or the time ends it.
function Orders.BaseHeld(bot, lane)
	if not CalledOff("base") then
		return false
	end
	local _, tier = FrontTower(GetOpposingTeam(), LANE_NAME[lane])
	if tier < 3 then
		return false
	end
	local off = state.callOffs.base
	if bot:GetActiveMode() == PUSH_MODE[lane] and bot._baseHeldFor ~= off then
		bot._baseHeldFor = off
		Log("%s push-held why=base-off lane=%s des=%.2f", Short(bot), LANE_NAME[lane], bot:GetActiveModeDesire())
	end
	return true
end

-- The push, farm and Roshan modes: is this bot called to the Tormentor by a human? They stand down for it then (Roshan
-- only before the take has started). Logs a mode that holds the bot all the same, once per mode: tormentor-held.
function Orders.TormentorCalled(bot)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.tormentor == nil then
		return false
	end
	local mode, now = bot:GetActiveMode(), DotaTime()
	if entry.mode ~= mode then
		entry.mode, entry.modeSince = mode, now
	elseif mode ~= BOT_MODE_ASSEMBLE_WITH_HUMANS and now - entry.modeSince >= 3 then
		entry.held = entry.held or {}
		if not entry.held[mode] then
			entry.held[mode] = true
			local asked = entry.asked
			Log(
				"%s tormentor-held id=%d mode=%s des=%.2f order=%.2f asked=%s",
				Short(bot),
				order.id,
				BUSY_MODE_NAMES[mode] or tostring(mode),
				bot:GetActiveModeDesire(),
				BaseDesire(bot, order),
				type(asked) == "number" and string.format("%.2f", asked) or tostring(asked or "-")
			)
		end
	end
	return true
end

-- The bot's strongest tower defence desire from the last second (Orders.DefenderDesire keeps every lane's, as the
-- engine reads it), else nil.
local function DefendDesireNow(bot)
	local best = nil
	for _, read in pairs(bot._defendRead or {}) do
		if DotaTime() - read.t <= 1 and (best == nil or read.d > best) then
			best = read.d
		end
	end
	return best
end

-- A trade: a hero hit the bot in a fight. A gank or a chase near an enemy is none (game 256, t=2675).
local function Trading(bot)
	return InFight(bot) and not IsChasing(bot)
end

-- mode_team_roam_generic.lua GetDesire: is this bot called to the Tormentor by a human and not trading blows with a hero?
-- The team roam stands down then, as the push and farm modes do (Orders.TormentorCalled; game 256). `desire`: the team
-- roam's own. Logs, once per order while that was above 0.5: <hero> tormentor-roam-off id= des=.
function Orders.TormentorRoamOff(bot, desire)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.tormentor == nil or Trading(bot) then
		return false
	end
	if (desire or 0) > 0.5 and not entry.roamOffLogged then
		entry.roamOffLogged = true
		Log("%s tormentor-roam-off id=%d des=%.2f", Short(bot), order.id, desire)
	end
	return true
end

-- mode_assemble_with_humans_generic.lua GetDesire: the desire of a human's Tormentor order for this bot, else nil (the
-- mode's own call decides then, or a fight the bot is in). A fight is a trade (Trading), not a chase: a gank or a roam
-- holds no called bot (game 256, t=2675). The order outbids Valve's roam when it holds the bot (Rules.TormentorLatch,
-- once per mode: tormentor-outbid), unless a retreat or a defence reads as much as the order (Rules.TormentorOrderDesire).
-- entry.asked: what it asked last (tormentor-held asked=).
function Orders.TormentorDesire(bot)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.tormentor == nil then
		return nil
	end
	if order.tier == "ask" and Trading(bot) then
		entry.asked = "fight"
		return nil
	end
	local mode = bot:GetActiveMode()
	local name = BUSY_MODE_NAMES[mode]
	local modeDesire = bot:GetActiveModeDesire()
	local latch = Rules.TormentorLatch(entry.tormentorOutbid, name, modeDesire)
	if latch ~= entry.tormentorOutbid then
		entry.tormentorOutbid = latch
		if entry.tormentorOutbidMode ~= name then
			entry.tormentorOutbidMode = name
			Log(
				"%s tormentor-outbid id=%d mode=%s des=%.2f order=%.2f",
				Short(bot),
				order.id,
				tostring(name),
				modeDesire or -1,
				latch
			)
		end
	end
	local desire = YieldToDodge(
		bot,
		order,
		Rules.TormentorOrderDesire(
			BaseDesire(bot, order),
			entry.tormentorOutbid,
			RetreatDesireNow(bot),
			DefendDesireNow(bot)
		)
	)
	entry.asked = desire
	return desire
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

-- Defend.GetDefendDesire's last step: `desire`, held down to Rules.DefenderCap on the lane this bot defended before it
-- answered a single ping (Rules.DefendsThere), while the assemble mode asks for that order (entry.askedAt: not during a
-- fight that mode leaves alone, nor once the order is over).
local DEFENDER_ASK_FRESH = 0.5
function Orders.DefenderDesire(bot, lane, desire)
	-- Every lane's final defend desire, for a Tormentor order's outbid (DefendDesireNow).
	bot._defendRead = bot._defendRead or {}
	local read = bot._defendRead[lane]
	if read == nil then
		read = {}
		bot._defendRead[lane] = read
	end
	read.d, read.t = desire, DotaTime()
	local entry = EntryOf(state.order, bot)
	if entry == nil or entry.defendLane == nil or LANE_OF[entry.defendLane] ~= lane then
		return desire
	end
	entry.defendDesire = desire
	if DotaTime() - (entry.askedAt or -999) > DEFENDER_ASK_FRESH or Orders.ForBot(bot) == nil then
		return desire
	end
	return Rules.DefenderCap(desire)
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

-- "ready" / "cooldown" / "none": the bot's TP scroll or Boots of Travel (the items objective_travel.lua uses). Passive
-- boots (7.42) are not a TP item (#684, game 341: they read castable and the order walk never said why=cooldown).
local function TpState(bot)
	local held = false
	for _, slot in ipairs({ 15, 0, 1, 2, 3, 4, 5 }) do
		local ok, item = pcall(function()
			return bot:GetItemInSlot(slot)
		end)
		if ok and item ~= nil then
			local name = item:GetName()
			local tpItem = name == "item_tpscroll" or name == "item_travel_boots" or name == "item_travel_boots_2"
			if tpItem and not item:IsPassive() then
				if item:IsFullyCastable() then
					return "ready"
				end
				held = true
			end
		end
	end
	return held and "cooldown" or "none"
end

-- A forced order (force near or force all, every kind) or a Tormentor call: a TP (or Twin Gate) toward loc at once when
-- it is clearly faster than walking (objective_travel.lua: 8s saved; it prints [SHy-TRAVEL] ... for=order). Game 077:
-- under a force-all push Spirit Breaker (12857 away) walked 15s before the push mode's own TP rule fired, and Largo
-- (10066) walked and was caught, so push and defend call this too (Orders.TravelThink), before their modes walk. No TP
-- under Orders.LEAVE_HP or while hit by a hero (ObjectiveTravel.Go). A far bot that walks logs why, at most every 5s
-- (`order-walk why=enemy-near|low-hp|danger|rooted|no-scroll|cooldown|eta`). With a visible enemy hero within
-- TP_ENEMY_RADIUS it walks clear of it toward our side first; a TP that was broken is tried again once the guards allow
-- (`order-tp-retry try=`). True when it gave the bot an action (also while it channels the TP).
local function TravelFar(bot, order, loc)
	if (order.tier == "ask" and order.tormentor == nil) or loc == nil then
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
			-- A retreat or low HP soon after this ends the order (Orders.ForBot, Rules.MetEnemy).
			if entry ~= nil then
				entry.walkHoldAt = DotaTime()
			end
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
-- order skips the outnumbered limit (the human insisted, and a force brings more bots), not the tower dive. A defender
-- (entry.defendLane) also goes back once the enemy is Rules.DEFENDER_LEASH away from its tower.
local function ChaseStopWhy(bot, order, entry, target)
	local targetLoc = target ~= nil and target:GetLocation() or order.loc
	local towerLoc = entry.defendLane ~= nil and order.defended ~= nil and order.defended[entry.defendLane] or nil
	if towerLoc ~= nil and Dist(towerLoc, targetLoc) > Rules.DEFENDER_LEASH then
		return "left-tower"
	end
	if order.kind ~= "gank" and order.kind ~= "chase" then
		return nil
	end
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
	-- A bot that came into their base while its siege is called off walks out (KeepBaseOut).
	local baseOut = BaseOutFor(bot)
	if baseOut ~= nil then
		return YieldToDodge(bot, nil, BaseOutDesire(bot, baseOut))
	end
	local order, entry = Orders.ForBot(bot)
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
		local stopWhy = ChaseStopWhy(bot, order, entry, target)
		if stopWhy ~= nil then
			LeaveOrder(order, entry, stopWhy)
			return nil
		end
		entry.askedAt = DotaTime()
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
	return Desire(bot, order, entry)
end

-- mode_assemble_generic.lua Think: carries out the order. Returns true when it gave the bot an action.
function Orders.AssembleThink(bot)
	local danger, dangerEntry = DangerFor(bot)
	if danger ~= nil then
		NoteObey(bot, danger, dangerEntry)
		-- Out of their base: toward our side. Straight away from the ping can lead deeper into it.
		if danger.baseLoc ~= nil then
			bot:Action_MoveToLocation(Fu.GetTeamFountain())
		else
			bot:Action_MoveToLocation(Fu.VectorAway(bot:GetLocation(), danger.loc, 800))
		end
		return true
	end
	if BaseOutFor(bot) ~= nil then
		bot:Action_MoveToLocation(Fu.GetTeamFountain())
		return true
	end
	local order, entry = Orders.ForBot(bot)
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

-- mode_assemble_with_humans_generic.lua Think: carries out a human's Tormentor order (KeepTormentor decides): go there,
-- wait at our spot beside it, then hit it. True when this bot is on it (the mode's own Think waits then).
function Orders.TormentorThink(bot)
	local order, entry = Orders.ForBot(bot)
	if order == nil or order.tormentor == nil then
		return false
	end
	NoteObey(bot, order, entry)
	local torm = order.tormentor
	if Fu.CanNotUseAction(bot) or TravelFar(bot, order, torm.wait) then
		return true
	end
	if torm.start ~= nil then
		if Fu.IsTormentor(torm.unit) and GetUnitToUnitDistance(bot, torm.unit) <= 1600 then
			-- The hero scripts use their spells on it while this is set (Fu.IsDoingTormentor).
			bot.tormentor_state = true
			bot:Action_AttackUnit(torm.unit, true)
		else
			bot:Action_MoveToLocation(torm.spot)
		end
	elseif torm.scout == bot:GetPlayerID() then
		bot:Action_MoveToLocation(torm.spot)
	elseif DotaTime() >= (entry.stepAt or -999) then
		entry.stepAt = DotaTime() + 1.5
		bot:Action_MoveToLocation(torm.wait + RandomVector(250))
	end
	return true
end

return Orders
