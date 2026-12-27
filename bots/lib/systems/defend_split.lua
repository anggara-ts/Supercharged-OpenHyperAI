-- Split defence while the team pushes or takes Roshan (#294, maintainer decisions 2026-12-23; the rules and their
-- reasons are in bots/lib/systems/defend_split_rules.lua, tested in tests/test_defend_split_rules.lua).
--
--   DefendSplit.TeamRead(team)          once a second per team: each lane's threat (hero push, covered creeps, sent,
--                                       open creeps), the base creeps' cover, enemy heroes at our base rims, Roshan's HP;
--                                       sends one bot to each open creep-only T1 / T2 lane while the team pushes or takes
--                                       Roshan (game 242), and keeps it there until the wave is gone
--   DefendSplit.DefendDesire(threshold, team, openGoesOn)
--                                       the team defend desire without the covered and sent creep-only lanes (and, with
--                                       openGoesOn, the open T1 / T2 ones), and whether the base creeps are covered (the
--                                       strength push and the Roshan window read these)
--   DefendSplit.Defenders(team)         who is assigned to defend: { { id, name, lane, kind = "rim" | "claim" | "send" } }
--   DefendSplit.DefenderOf(bot)         this bot's creep-only rim or sent lane and its defend desire (nil: not a split
--                                       defender)
--   DefendSplit.SendOf(bot)             the open lane this bot was sent to (nil: none)
--   DefendSplit.SentTo(team, lane)      the name of the bot sent to the lane (nil: none), without a new read
--   DefendSplit.SendDesire(bot, l, d)   the sent bot's defend desire on its lane (defend.lua wraps the defend modes)
--   DefendSplit.PushDesire(bot, d)      a split defender's push desire, kept under its defend desire
--   DefendSplit.RoshanYield(bot, alive) the Roshan mode yields for a split defender, and drops for enemy heroes at our base
--   DefendSplit.PickDist(member, rim)   the base rim pick's distance with a ready TP (not wired yet: #346 / #394 own that loop)
--   DefendSplit.Eta(unit, loc)          seconds to loc, walk or TP (ObjectiveTravel.Best), cached 1s per unit
-- Logs: [SHy-DEFEND] split-read (on change), split-open-send / split-open-none / split-open-release, split-eta
-- (PickDist only), [SHy-PUSH] push-yield why=split-defend, [SHy-ROSH] split-yield, [SHy-ROSH] base-drop / base-keep.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_split_rules")
local ObjectiveTravel = require(GetScriptDirectory() .. "/lib/systems/objective_travel")
-- The danger read before a TP to an open lane (the wave watch's TP check, #333 game 120). Pure rules / a team snapshot.
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
local WaveRules = require(GetScriptDirectory() .. "/lib/systems/wave_watch_rules")

local DefendSplit = { Rules = Rules }

local LANES = { LANE_TOP or 1, LANE_MID or 2, LANE_BOT or 3 }
local LANE_NAMES = { [LANE_TOP or 1] = "top", [LANE_MID or 2] = "mid", [LANE_BOT or 3] = "bot" }
local states = {}

local function Defend()
	return require(GetScriptDirectory() .. "/lib/systems/defend")
end

local function LaneName(lane)
	return LANE_NAMES[lane] or tostring(lane)
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function TeamName(team)
	return team == TEAM_DIRE and "dire" or "radiant"
end

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

local function TeamState(team)
	local state = states[team]
	if state == nil then
		state = {
			at = -999,
			read = nil,
			logKey = nil,
			logAt = -999,
			roshSamples = {},
			buildingSamples = {},
			-- The open-lane sends (game 242): { [lane] = { id, unit, name, at, eta, how, ... } }, the bots released by
			-- the time limit { [lane] = { [player id] = until } }, and the nobody-to-send log's throttle per lane.
			sends = {},
			sendSkip = {},
			noneLog = {},
		}
		states[team] = state
	end
	return state
end

-- Is this allied bot in the team's push group: in a push mode, or raised into a group push in the last 2s (the strength
-- push's join, bot._strengthPushAt; #87's advantage windows and group pushes, bot._groupPushJoin)? The wave watch's own
-- test (wave_watch.lua InPushGroup, a chunk local there).
local PUSH_MODES = nil
local function InPushGroup(unit, now)
	PUSH_MODES = PUSH_MODES
		or { [BOT_MODE_PUSH_TOWER_TOP] = true, [BOT_MODE_PUSH_TOWER_MID] = true, [BOT_MODE_PUSH_TOWER_BOT] = true }
	if PUSH_MODES[unit:GetActiveMode()] then
		return true
	end
	if now - (unit._strengthPushAt or -999) <= 2 then
		return true
	end
	local join = unit._groupPushJoin
	return join ~= nil and now - (join.at or -999) <= 2
end

local DEFEND_MODE_LANES = nil
local function DefendModeLane(mode)
	DEFEND_MODE_LANES = DEFEND_MODE_LANES
		or {
			[BOT_MODE_DEFEND_TOWER_TOP] = LANE_TOP or 1,
			[BOT_MODE_DEFEND_TOWER_MID] = LANE_MID or 2,
			[BOT_MODE_DEFEND_TOWER_BOT] = LANE_BOT or 3,
		}
	return DEFEND_MODE_LANES[mode]
end

-- Our living heroes (no illusion, no Meepo clone) with what the open-lane send reads, and how many of our bots are in
-- the push group and in the Roshan mode.
local function TeamMembers(team, now)
	local list, pushGroup, inRoshan = {}, 0, 0
	for slot = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and not member:IsIllusion()
			and not Fu.IsMeepoClone(member)
		then
			local mode = member:GetActiveMode()
			local isBot = member:IsBot()
			local inPush = InPushGroup(member, now)
			if isBot and inPush then
				pushGroup = pushGroup + 1
			end
			if isBot and mode == BOT_MODE_ROSHAN then
				inRoshan = inRoshan + 1
			end
			list[#list + 1] = {
				unit = member,
				id = member:GetPlayerID(),
				name = ShortName(member),
				bot = isBot,
				inPush = inPush,
				mode = mode,
			}
		end
	end
	return list, pushGroup, inRoshan
end

-- Alive enemy heroes last seen within radius of any of the points, no longer than HERO_SEEN_SECONDS ago (last-seen data
-- only: no API call on an unseen hero).
local function EnemyHeroesNear(points, radius)
	local count = 0
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			if seen ~= nil and seen.location ~= nil and (seen.time_since_seen or 999) <= Rules.HERO_SEEN_SECONDS then
				for _, point in ipairs(points) do
					if point ~= nil and Dist(point, seen.location) <= radius then
						count = count + 1
						break
					end
				end
			end
		end
	end
	return count
end

local function AlliesNear(points, radius)
	local count = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if ally ~= nil and ally:IsAlive() and not ally:IsIllusion() then
			for _, point in ipairs(points) do
				if point ~= nil and GetUnitToLocationDistance(ally, point) <= radius then
					count = count + 1
					break
				end
			end
		end
	end
	return count
end

-- The wave watch's claims (#333, outer T1 / T2 waves): { [lane] = count } and the list.
local function Claims(team)
	local byLane, list = {}, {}
	local ok, WaveWatch = pcall(require, GetScriptDirectory() .. "/lib/systems/wave_watch")
	local state = ok and type(WaveWatch) == "table" and WaveWatch.byTeam ~= nil and WaveWatch.byTeam[team] or nil
	for _, claim in pairs(state ~= nil and state.claims or {}) do
		if claim ~= nil and claim.lane ~= nil then
			byLane[claim.lane] = (byLane[claim.lane] or 0) + 1
			list[#list + 1] = claim
		end
	end
	return byLane, list
end

local function AssignmentRims(assignment)
	local rims = {}
	if assignment == nil or not assignment.active then
		return rims
	end
	for lane, rim in pairs(assignment.rims or {}) do
		rims[#rims + 1] = {
			lane = lane,
			why = rim.why,
			heroes = rim.heroes or 0,
			assigned = (assignment.count or {})[lane] or 0,
			loc = rim.loc,
		}
	end
	table.sort(rims, function(a, b)
		return tostring(a.lane) < tostring(b.lane)
	end)
	return rims
end

-- Our base buildings (tier-3 towers, barracks, tier-4 towers, the Ancient) still standing.
local function BaseBuildings(team)
	local list = {}
	for _, id in ipairs({ TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3, TOWER_BASE_1, TOWER_BASE_2 }) do
		local tower = id ~= nil and GetTower(team, id) or nil
		if tower ~= nil and tower:IsAlive() then
			list[#list + 1] = tower
		end
	end
	for id = 0, 5 do
		local ok, rax = pcall(GetBarracks, team, id)
		if ok and rax ~= nil and rax:IsAlive() then
			list[#list + 1] = rax
		end
	end
	local ancient = GetAncient(team)
	if ancient ~= nil and ancient:IsAlive() then
		list[#list + 1] = ancient
	end
	return list
end

local function Sample(samples, now, hp)
	samples[#samples + 1] = { t = now, hp = hp }
	while #samples > 8 or (#samples > 0 and now - samples[1].t > 8) do
		table.remove(samples, 1)
	end
end

-- The building nearest to the enemy heroes at a rim, and how many seconds it has at its HP loss rate (nil: not losing).
local function ThreatenedBuilding(state, team, rims, now)
	local best, bestDist = nil, math.huge
	local buildings = nil
	for _, rim in ipairs(rims) do
		if (rim.heroes or 0) > 0 and rim.loc ~= nil then
			buildings = buildings or BaseBuildings(team)
			for _, building in ipairs(buildings) do
				local d = GetUnitToLocationDistance(building, rim.loc)
				if d < bestDist then
					best, bestDist = building, d
				end
			end
		end
	end
	if best == nil then
		return nil, nil
	end
	local samples = state.buildingSamples[best]
	if samples == nil then
		samples = {}
		state.buildingSamples = { [best] = samples }
	end
	Sample(samples, now, best:GetHealth())
	local rate = Rules.LossRate(samples, now, 6, 2)
	if rate == nil or rate <= 0 then
		return best, nil
	end
	return best, best:GetHealth() / rate
end

local function ReadRoshan(state, now)
	local gameStates = Fu.Utils.GameStates or {}
	local roshan = gameStates.roshHandle
	if Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		Sample(state.roshSamples, now, roshan:GetHealth())
		state.roshHp, state.roshSeenAt = roshan:GetHealth(), now
	end
	state.roshRate = Rules.LossRate(state.roshSamples, now, 5, 2)
end

-- The open-lane send (#294, game 242; Rules.PickSender / KeepSender): [SHy-DEFEND] split-open-send and
-- split-open-release on the event, split-open-none (nobody to send: the push goes on) per lane on a change of the
-- reasons at most every 5s, and every 15s while they stay.
local function TowerHp(entry)
	local building = entry.building
	if building == nil or building:IsNull() or not building:IsAlive() then
		return nil
	end
	return building:GetHealth() / math.max(1, building:GetMaxHealth())
end
local function HpText(hp)
	return hp ~= nil and string.format("%.2f", hp) or "-"
end
local function LogSend(team, entry, send, cands, busyWhy, now)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s split-open-send lane=%s bot=%s eta=%.0f how=%s why=nearest inPush=%s tier=%d desire=%.2f towerHp=%s cands=%d busy=%s team=%s",
			now,
			send.name,
			LaneName(entry.lane),
			send.name,
			send.eta or -1,
			tostring(send.how),
			send.inPush and "yes" or "no",
			entry.tier or 0,
			entry.desire or 0,
			HpText(send.towerHp),
			cands,
			tostring(busyWhy),
			TeamName(team)
		)
	)
end
local function LogRelease(entry, send, why, now)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s split-open-release lane=%s why=%s held=%.0f arrived=%s towerHp=%s->%s desire=%.2f heroes=%d",
			now,
			send.name,
			LaneName(entry.lane),
			why,
			now - send.at,
			-- Seconds from the send to the bot's arrival within Rules.DEFENDER_RADIUS of the building ("no": never).
			send.arrivedAt ~= nil and string.format("%.0f", send.arrivedAt - send.at) or "no",
			HpText(send.towerHp),
			HpText(TowerHp(entry)),
			entry.desire or 0,
			entry.heroes or 0
		)
	)
end
local function LogNone(state, team, entry, why, busyWhy, now)
	local last = state.noneLog[entry.lane]
	if last ~= nil and not ((why ~= last.why and now - last.at >= 5) or now - last.at >= 15) then
		return
	end
	state.noneLog[entry.lane] = { why = why, at = now }
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s split-open-none lane=%s why=%s tier=%d desire=%.2f towerHp=%s busy=%s",
			now,
			TeamName(team),
			LaneName(entry.lane),
			why,
			entry.tier or 0,
			entry.desire or 0,
			HpText(TowerHp(entry)),
			tostring(busyWhy)
		)
	)
end

-- [SHy-DEFEND] split-tp-fog-pass (#333, 2026-12-24 live): the near count let a TP to the lane through that the whole
-- missing count would refuse (WaveRules.TpFogPass). At most once per 10s per team and lane.
local fogPassLogAt = {}
local function LogSplitFogPass(team, entry, read)
	if not WaveRules.TpFogPass(read) then
		return
	end
	local now, key = DotaTime(), team * 10 + (entry.lane or 0)
	if now < (fogPassLogAt[key] or -999) then
		return
	end
	fogPassLogAt[key] = now + 10
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s split-tp-fog-pass lane=%s tier=%d missing=%d missingNear=%d danger=%d strength=%d",
			now,
			TeamName(team),
			LaneName(entry.lane),
			entry.tier or 0,
			read.missing or 0,
			read.missingNear or 0,
			read.danger or 0,
			read.strength or 0
		)
	)
end

-- The wave watch's TP check at the lane's tower (WaveRules.TpClaimCheck; #333 game 120: a lone TP to a river T1 with
-- enemies in the fog). Returns "fog" | "danger" when a TP there is refused, else nil.
local function TpRisk(team, entry)
	local loc = entry.loc
	local read = {
		missing = DangerMap.Missing(team),
		-- Like the wave watch: only the missing that could reach the building count for the fog rule (#333,
		-- 2026-12-24 live t=1880: `split-open-none ... tp-fog:2` with three of the four missing last seen top).
		missingNear = WaveRules.MissingNear(DangerMap.Enemies(team), { loc }),
		riverSide = WaveRules.RiverSide(entry.tier or 1, DangerMap.FarSide(loc)),
		danger = DangerMap.Danger(loc, team),
		strength = 1 + DangerMap.AlliesNear(loc, DangerMap.Rules.ALLY_RADIUS),
		strictness = DangerMap.Strictness,
	}
	local ok, why = WaveRules.TpClaimCheck(read)
	if ok then
		LogSplitFogPass(team, entry, read)
		return nil
	end
	return why or "danger"
end

-- Picks the bot to send to an open creep-only T1 / T2 lane (Rules.PickSender: the nearest by eta, a ready TP counted;
-- a push-group bot only within Rules.PUSH_SEND_ETA, and while the group keeps Rules.PUSH_KEEP). Nobody: the lane stays
-- open and the push goes on. pushLeft: bots in the push group now. Returns the bot sent (nil: none).
local function PickSend(state, team, entry, members, assignment, claimList, busyWhy, pushLeft, now)
	local claimed, sentIds = {}, {}
	for _, claim in ipairs(claimList or {}) do
		if claim.unitName ~= nil then
			claimed[claim.unitName] = true
		end
	end
	for _, send in pairs(state.sends) do
		sentIds[send.id] = true
	end
	local rimAssign = assignment ~= nil and assignment.active and assignment.assign or {}
	local laneSkip = state.sendSkip[entry.lane] or {}
	local candidates = {}
	local tpRisk, tpRead = nil, false
	for i, m in ipairs(members) do
		local unit = m.unit
		local defendLane = DefendModeLane(m.mode)
		local eta, how = DefendSplit.Eta(unit, entry.loc)
		if how == "tp" and not tpRead then
			tpRead = true
			tpRisk = TpRisk(team, entry)
		end
		candidates[i] = {
			human = not m.bot,
			laning = unit.isInLanePhase == true,
			hp = Fu.GetHP(unit),
			busy = claimed[unit:GetUnitName()] == true
				or rimAssign[m.id] ~= nil
				or sentIds[m.id] == true
				or m.mode == BOT_MODE_ROSHAN
				or (defendLane ~= nil and defendLane ~= entry.lane),
			-- 1600: the TP rule casts no TP with an enemy hero this close (ability_item_usage_generic.lua, nearbyEnemyCount).
			fight = #(Fu.GetNearbyHeroes(unit, 1600, true, BOT_MODE_NONE) or {}) > 0,
			skipped = now < (laneSkip[m.id] or -999),
			inPush = m.inPush,
			pushLeft = pushLeft,
			tpRisk = how == "tp" and tpRisk or nil,
			eta = eta,
			how = how,
		}
	end
	local pick, why = Rules.PickSender(candidates)
	if pick == nil then
		LogNone(state, team, entry, why, busyWhy, now)
		return nil
	end
	local m, c = members[pick], candidates[pick]
	local send = {
		id = m.id,
		unit = m.unit,
		name = m.name,
		at = now,
		eta = c.eta,
		how = c.how,
		inPush = m.inPush,
		towerHp = TowerHp(entry),
	}
	state.sends[entry.lane] = send
	state.noneLog[entry.lane] = nil
	LogSend(team, entry, send, #candidates, busyWhy, now)
	return send
end

-- Keeps or releases the bots sent before (Rules.KeepSender), then sends one bot to each open creep-only T1 / T2 lane
-- while the team pushes or takes Roshan (Rules.TeamBusy). Sets entry.sent (the sent bot's name) for the lane states.
local function UpdateSends(state, team, lanes, assignment, claimList, now)
	local sends, skip = state.sends, state.sendSkip
	for _, entry in ipairs(lanes) do
		local send = sends[entry.lane]
		if send ~= nil then
			local unit = send.unit
			local alive = unit ~= nil and not unit:IsNull() and unit:IsAlive()
			if (entry.heroes or 0) == 0 and (entry.desire or 0) >= Rules.KEEP_DESIRE then
				send.quietSince = nil
			else
				send.quietSince = send.quietSince or now
			end
			if
				alive
				and send.arrivedAt == nil
				and entry.loc ~= nil
				and GetUnitToLocationDistance(unit, entry.loc) <= Rules.DEFENDER_RADIUS
			then
				send.arrivedAt = now
			end
			local keep, why = Rules.KeepSender({
				alive = alive,
				heroes = entry.heroes,
				outer = entry.outer,
				quietFor = send.quietSince ~= nil and now - send.quietSince or 0,
				heldFor = now - send.at,
			})
			if not keep then
				sends[entry.lane] = nil
				if why == "timeout" then
					skip[entry.lane] = skip[entry.lane] or {}
					skip[entry.lane][send.id] = now + Rules.SEND_SKIP
				end
				LogRelease(entry, send, why, now)
			end
		end
	end
	local members, busy, busyWhy, pushLeft = nil, false, nil, 0
	for _, entry in ipairs(lanes) do
		if sends[entry.lane] == nil and entry.outer == true and entry.loc ~= nil then
			local laneState = Rules.LaneState({
				desire = entry.desire,
				threshold = Rules.SEND_THRESHOLD,
				heroes = entry.heroes,
				defenders = entry.defenders,
			})
			if laneState == "open" then
				if members == nil then
					local inRoshan
					members, pushLeft, inRoshan = TeamMembers(team, now)
					busy, busyWhy = Rules.TeamBusy(pushLeft, inRoshan)
				end
				if busy then
					local sent = PickSend(state, team, entry, members, assignment, claimList, busyWhy, pushLeft, now)
					-- A second open lane in the same read: the push group is one smaller.
					if sent ~= nil and sent.inPush then
						pushLeft = pushLeft - 1
					end
				end
			end
		end
		local send = sends[entry.lane]
		entry.sent = send ~= nil and send.name or nil
	end
end

function DefendSplit.TeamRead(team)
	team = team or GetTeam()
	local state = TeamState(team)
	local now = DotaTime()
	if state.read ~= nil and now - state.at < 1 and now >= state.at then
		return state.read
	end
	state.at = now
	local Def = Defend()
	local okA, assignment = pcall(Def.BaseSummary)
	local rims = AssignmentRims(okA and assignment or nil)
	local rimByLane = {}
	for _, rim in ipairs(rims) do
		rimByLane[rim.lane] = rim
	end
	local claimsByLane, claimList = Claims(team)
	local lanes = {}
	for _, lane in ipairs(LANES) do
		local desire = GetDefendLaneDesire(lane) or 0
		local entry = { lane = lane, desire = desire, heroes = 0, defenders = 0 }
		if desire >= 0.1 then
			local okB, furthest = pcall(Def.GetFurthestBuildingOnLane, lane)
			local building = okB and type(furthest) == "table" and furthest[1] or nil
			local points = { GetLaneFrontLocation(team, lane, 0) }
			if building ~= nil and building:IsAlive() then
				points[#points + 1] = building:GetLocation()
				-- The open-lane send (game 242) is for a T1 / T2: a T3 or deeper is the base assignment's.
				local tier = furthest[3]
				if type(tier) == "number" and tier >= 1 then
					entry.tier, entry.outer, entry.loc = tier, tier <= 2, building:GetLocation()
					entry.building = building
				end
			end
			entry.heroes = EnemyHeroesNear(points, Rules.HERO_RADIUS)
			entry.defenders = AlliesNear(points, Rules.DEFENDER_RADIUS) + (claimsByLane[lane] or 0)
			local rim = rimByLane[lane]
			if rim ~= nil then
				entry.heroes = math.max(entry.heroes, rim.heroes or 0)
				entry.defenders = entry.defenders + (rim.assigned or 0)
			end
		end
		lanes[#lanes + 1] = entry
	end
	local okS, errS = pcall(UpdateSends, state, team, lanes, okA and assignment or nil, claimList, now)
	if not okS and not DefendSplit._sendErrorLogged then
		DefendSplit._sendErrorLogged = true
		pcall(print, string.format("[SHy-ERROR] t=%.0f defend-split send: %s", now, tostring(errS)))
	end
	local baseCovered, baseWhy = Rules.BaseCovered(rims)
	local baseHeroes = 0
	for _, rim in ipairs(rims) do
		baseHeroes = math.max(baseHeroes, rim.heroes or 0)
	end
	ReadRoshan(state, now)
	local building, buildingLeft = ThreatenedBuilding(state, team, rims, now)
	state.read = {
		at = now,
		lanes = lanes,
		rims = rims,
		baseCovered = baseCovered,
		baseWhy = baseWhy,
		baseHeroes = baseHeroes,
		building = building,
		buildingLeft = buildingLeft,
		assignment = okA and assignment or nil,
		sends = state.sends,
		roshHp = state.roshHp,
		roshSeenAt = state.roshSeenAt,
		roshRate = state.roshRate,
	}
	return state.read
end

-- [SHy-DEFEND] split-read: on a change of the lane states or the base cover, at most every 2s (and every 15s while a
-- threat stays).
local function LogRead(team, read, threshold, desire, raw, states, openGoesOn)
	local state = TeamState(team)
	local parts, any = {}, false
	for _, l in ipairs(read.lanes) do
		local s = states[l.lane]
		if s ~= nil then
			any = true
			-- /t<tier>: the lane's furthest building (1-2: an outer lane the split sends a bot to; 0: not read).
			parts[#parts + 1] = string.format(
				"%s:%s/%.2f/h%d/d%d/t%d",
				LaneName(l.lane),
				s,
				l.desire,
				l.heroes,
				l.defenders,
				l.tier or 0
			)
		end
	end
	local key = table.concat(parts, ",") .. "|" .. tostring(read.baseWhy)
	local now = DotaTime()
	if not any and read.baseWhy == "no-rim" then
		state.logKey = key
		return
	end
	if (key ~= state.logKey and now - state.logAt >= 2) or now - state.logAt >= 15 then
		state.logKey, state.logAt = key, now
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s split-read desire=%.2f raw=%.2f threshold=%.2f base=%s lanes=%s openLanes=%s",
				now,
				TeamName(team),
				desire,
				raw,
				threshold,
				tostring(read.baseWhy),
				#parts > 0 and table.concat(parts, ",") or "-",
				-- Whose read this is: the strength push leaves an open T1 / T2 lane out (skip), the Roshan call counts it.
				openGoesOn and "skip" or "count"
			)
		)
	end
end

-- The team defend desire for the push / Roshan call (threshold: the desire that ends them), the raw one, and whether the
-- base creeps are covered. openGoesOn (the strength push, game 242): an open creep-only T1 / T2 lane does not count
-- either, also when nobody could be sent to it (Rules.CountsForPush). The Roshan call leaves it unset: only a covered
-- or sent lane is left out there.
function DefendSplit.DefendDesire(threshold, team, openGoesOn)
	team = team or GetTeam()
	threshold = threshold or 0.4
	local read = DefendSplit.TeamRead(team)
	local raw = 0
	for _, l in ipairs(read.lanes) do
		raw = math.max(raw, l.desire or 0)
	end
	local desire, _, laneStates = Rules.TeamDefendDesire(read.lanes, threshold, openGoesOn == true)
	LogRead(team, read, threshold, desire, raw, laneStates, openGoesOn == true)
	return desire, read.baseCovered, raw
end

-- This bot's creep-only base rim (no enemy hero there), from the base assignment (nil: none).
local function RimLaneOf(read, bot)
	local assignment = read.assignment
	if assignment == nil or not assignment.active then
		return nil
	end
	local rimLane = (assignment.assign or {})[bot:GetPlayerID()]
	local rim = rimLane ~= nil and (assignment.rims or {})[rimLane] or nil
	if rim == nil or rim.why == nil or rim.why == "heroes" or (rim.heroes or 0) > 0 then
		return nil
	end
	return rimLane
end

-- The open creep-only T1 / T2 lane this bot was sent to (game 242; nil: none) and the send. Read from the team's last
-- read, not a new one (the defend modes ask it on every think); a read older than 3s sends nobody.
function DefendSplit.SendOf(bot)
	if bot == nil or Fu.IsMeepoClone(bot) then
		return nil, nil
	end
	local state = states[bot:GetTeam()]
	if state == nil or state.sends == nil or math.abs(DotaTime() - (state.at or -999)) > 3 then
		return nil, nil
	end
	local id = bot:GetPlayerID()
	for lane, send in pairs(state.sends) do
		if send.id == id then
			return lane, send
		end
	end
	return nil, nil
end

-- The living bot the split keeps sent to lane (nil: none), for the wave watch: it claims no wave there (#333, game 245
-- t=2191-2193). The team's last read only, like SendOf.
function DefendSplit.SentTo(team, lane)
	local state = states[team]
	if state == nil or state.sends == nil or math.abs(DotaTime() - (state.at or -999)) > 3 then
		return nil
	end
	local send = state.sends[lane]
	if send == nil or send.unit == nil or send.unit:IsNull() or not send.unit:IsAlive() then
		return nil
	end
	return send.name
end

-- The sent bot's defend desire on its lane (defend.lua wraps Defend.GetDefendDesire with it): at least
-- Rules.SEND_DESIRE (why=split-send), above the cuts that zero a creep-only T1 / T2 for a bot in a push group or without
-- an enemy hero there (GetDefendDesireHelper "push-group", "no-heroes"). Not while an enemy hero is within 1200 of it
-- (it fights first). Returns the desire and whether it was raised.
function DefendSplit.SendDesire(bot, lane, desire)
	if type(desire) ~= "number" or desire >= Rules.SEND_DESIRE then
		return desire, false
	end
	local sendLane = DefendSplit.SendOf(bot)
	if sendLane == nil or sendLane ~= lane then
		return desire, false
	end
	if #(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) > 0 then
		return desire, false
	end
	bot._defendWhy = "split-send"
	return Rules.SEND_DESIRE, true
end

-- This bot's creep-only rim (no enemy hero there) or the open lane it was sent to, and its defend desire (the highest
-- of its last lane reads).
function DefendSplit.DefenderOf(bot)
	if bot == nil or not bot:IsAlive() or bot:IsIllusion() then
		return nil, nil
	end
	local read = DefendSplit.TeamRead(bot:GetTeam())
	local rimLane = RimLaneOf(read, bot)
	if rimLane == nil then
		rimLane = DefendSplit.SendOf(bot)
	end
	if rimLane == nil then
		return nil, nil
	end
	local Def = Defend()
	local best = nil
	for _, lane in ipairs(LANES) do
		local desire = Def.LaneRead(bot, lane, 1.5)
		if desire ~= nil and (best == nil or desire > best) then
			best = desire
		end
	end
	return rimLane, best
end

-- Who is assigned to defend (for other systems, e.g. the push hold of #550): the base rims' bots (kind "rim"), the
-- wave watch's claimers on the outer towers (kind "claim") and the bots sent to an open creep-only lane (kind "send").
function DefendSplit.Defenders(team)
	team = team or GetTeam()
	local read = DefendSplit.TeamRead(team)
	local list = {}
	local assignment = read.assignment
	if assignment ~= nil and assignment.active then
		for slot = 1, #(GetTeamPlayers(team) or {}) do
			local member = GetTeamMember(slot)
			if member ~= nil then
				local lane = (assignment.assign or {})[member:GetPlayerID()]
				if lane ~= nil then
					list[#list + 1] = { id = member:GetPlayerID(), name = ShortName(member), lane = lane, kind = "rim" }
				end
			end
		end
	end
	local _, claims = Claims(team)
	for _, claim in ipairs(claims) do
		list[#list + 1] = {
			id = claim.id or claim.pid,
			name = (string.gsub(claim.unitName or "?", "npc_dota_hero_", "")),
			lane = claim.lane,
			kind = "claim",
		}
	end
	-- The bots sent to an open creep-only T1 / T2 lane (game 242).
	for lane, send in pairs(read.sends or {}) do
		list[#list + 1] = { id = send.id, name = send.name, lane = lane, kind = "send" }
	end
	return list
end

-- A split defender's push desire (every lane; StrengthPush.LaneDesire calls it first). Returns the desire, whether it
-- was capped, and whether the bot is a split defender now (its rim's defend desire applies: no strength floor for it).
function DefendSplit.PushDesire(bot, desire, lane)
	local rim, defend = DefendSplit.DefenderOf(bot)
	if rim == nil or defend == nil or defend < Rules.DEFENDER_MIN then
		return desire, false, false
	end
	local capped, did = Rules.DefenderCap(desire, defend)
	if did and DotaTime() >= (bot._splitPushLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._splitPushLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s push-yield why=split-defend lane=%s rim=%s desire=%.2f was=%.2f defend=%.2f kind=%s",
				DotaTime(),
				ShortName(bot),
				LaneName(lane),
				LaneName(rim),
				capped,
				desire,
				defend,
				-- rim: a creep-only base rim (the base assignment); send: an open T1 / T2 lane it was sent to (game 242).
				DefendSplit.SendOf(bot) == rim and "send" or "rim"
			)
		)
	end
	return capped, did, true
end

-- Seconds for the Roshan take still to kill him, for this bot (walk-in included when it is not at the pit yet).
local function RoshanKillLeft(bot, read)
	local gameStates = Fu.Utils.GameStates or {}
	local roshan = gameStates.roshHandle
	local pit = Fu.GetCurrentRoshanLocation()
	local hp = nil
	if read.roshHp ~= nil and read.roshSeenAt ~= nil and DotaTime() - read.roshSeenAt <= 5 then
		hp = read.roshHp
	else
		-- Not seen lately: the same estimate as mode_roshan_generic.lua TakeTimeNeeded (6000 + 130 per minute,
		-- unverified).
		hp = 6000 + 130 * math.max(0, DotaTime() / 60)
	end
	local estimate = 0
	if pit ~= nil then
		for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
			if
				ally ~= nil
				and ally:IsAlive()
				and not ally:IsIllusion()
				and GetUnitToLocationDistance(ally, pit) <= 1600
			then
				local secondsPerAttack = ally:GetSecondsPerAttack()
				if secondsPerAttack ~= nil and secondsPerAttack > 0 then
					-- Roshan's armor takes roughly half of right-click damage (TakeTimeNeeded's estimate).
					estimate = estimate + ally:GetAttackDamage() / secondsPerAttack * 0.5
				end
			end
		end
	end
	local measured = Fu.Utils.IsValidUnit(roshan) and read.roshRate or nil
	local left = Rules.KillLeft(hp, measured, estimate)
	if left ~= nil and pit ~= nil and GetUnitToLocationDistance(bot, pit) > 1600 then
		left = left + DefendSplit.Eta(bot, pit)
	end
	return left, hp, measured, estimate
end

-- The Roshan mode's yield (mode_roshan_generic.lua GetDesireHelper, after a human's Roshan call, so that call stays):
--   "split-defend"  this bot has a creep-only rim and its defend desire applies (the others keep taking Roshan), unless
--                   Roshan dies within Rules.FINISH_SECONDS anyway
--   "base-drop"     enemy heroes seen at our base rims and Roshan can't be killed before the building they push falls
--                   (held Rules.DROP_HOLD seconds)
-- nil: no yield. Errors yield nothing ([SHy-ERROR] once).
local function RoshanYieldRaw(bot, roshAlive)
	if not roshAlive then
		return nil
	end
	local now = DotaTime()
	local read = DefendSplit.TeamRead(bot:GetTeam())
	-- The yield applies before a take too (no take is started that it would end); the logs only when one is left.
	local inTake = bot:GetActiveMode() == BOT_MODE_ROSHAN
	local rim, defend = DefendSplit.DefenderOf(bot)
	if rim ~= nil and defend ~= nil and defend >= Rules.DEFENDER_MIN then
		local killLeft = RoshanKillLeft(bot, read)
		if Rules.DefenderLeavesRoshan(defend, killLeft) then
			if inTake and now >= (bot._splitRoshLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._splitRoshLogAt = now + 5
				pcall(
					print,
					string.format(
						"[SHy-ROSH] t=%.0f %s split-yield rim=%s defend=%.2f killLeft=%s",
						now,
						ShortName(bot),
						LaneName(rim),
						defend,
						killLeft ~= nil and string.format("%.0f", killLeft) or "-"
					)
				)
			end
			return "split-defend"
		end
	end
	if now < (bot._splitRoshDropUntil or -999) then
		return "base-drop"
	end
	if (read.baseHeroes or 0) < 1 then
		bot._splitRoshKey = nil
		return nil
	end
	local killLeft, hp, measured, estimate = RoshanKillLeft(bot, read)
	local returnSecs, returnHow = 0, "-"
	if read.building ~= nil and read.building:IsAlive() then
		returnSecs, returnHow = DefendSplit.Eta(bot, read.building:GetLocation())
	end
	local drop, why, budget = Rules.RoshanBaseDrop({
		heroes = read.baseHeroes,
		killLeft = killLeft,
		returnSecs = returnSecs,
		buildingLeft = read.buildingLeft,
	})
	if drop then
		bot._splitRoshDropUntil = now + Rules.DROP_HOLD
	end
	-- On a change of the verdict, and every DROP_HOLD seconds while it drops.
	local key = tostring(drop) .. "|" .. why
	if
		inTake
		and (key ~= bot._splitRoshKey or (drop and now >= (bot._splitRoshDropLogAt or -999)))
		and not Fu.IsMeepoClone(bot)
	then
		bot._splitRoshKey = key
		bot._splitRoshDropLogAt = now + Rules.DROP_HOLD
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s %s why=%s heroes=%d killLeft=%s budget=%s buildingLeft=%s return=%.0f how=%s roshHp=%.0f rate=%s est=%.0f building=%s",
				now,
				ShortName(bot),
				drop and "base-drop" or "base-keep",
				why,
				read.baseHeroes,
				killLeft ~= nil and string.format("%.0f", killLeft) or "-",
				budget ~= nil and string.format("%.0f", budget) or "-",
				read.buildingLeft ~= nil and string.format("%.0f", read.buildingLeft) or "-",
				returnSecs,
				tostring(returnHow),
				hp or -1,
				measured ~= nil and string.format("%.0f", measured) or "-",
				estimate or 0,
				read.building ~= nil and (string.gsub(read.building:GetUnitName() or "?", "^npc_dota_", "")) or "-"
			)
		)
	end
	return drop and "base-drop" or nil
end
function DefendSplit.RoshanYield(bot, roshAlive)
	local ok, why = pcall(RoshanYieldRaw, bot, roshAlive)
	if ok then
		return why
	end
	if not DefendSplit._roshErrorLogged then
		DefendSplit._roshErrorLogged = true
		pcall(print, string.format("[SHy-ERROR] t=%.0f defend-split roshan: %s", DotaTime(), tostring(why)))
	end
	return nil
end

-- Seconds for unit to reach loc, walk or TP (ObjectiveTravel.Best: a TP scroll or Boots of Travel off cooldown, the
-- 3s channel (2s for Boots of Travel 2), the walk from our tower nearest loc, only when it saves 8s), and how. Cached
-- 1s per unit and spot.
function DefendSplit.Eta(unit, loc)
	local now = DotaTime()
	local key = string.format("%.0f,%.0f", loc.x, loc.y)
	unit._splitEta = unit._splitEta or {}
	local cached = unit._splitEta[key]
	if cached ~= nil and now - cached.at < 1 and now >= cached.at then
		return cached.eta, cached.how
	end
	local ok, seconds, how = pcall(ObjectiveTravel.Best, unit, loc)
	if not ok or type(seconds) ~= "number" then
		local speed = math.max(100, unit:GetCurrentMovementSpeed() or 300)
		seconds, how = GetUnitToLocationDistance(unit, loc) / speed, "walk"
	end
	unit._splitEta[key] = { at = now, eta = seconds, how = how }
	return seconds, how
end

-- The defender pick's distance from member to a base rim, counting a ready TP (maintainer 2026-12-23: "yes count for TP
-- ready"). Logs [SHy-DEFEND] split-eta when the TP shortens it (on change, at most every 10s per bot and rim).
function DefendSplit.PickDist(member, rim)
	local walk = GetUnitToLocationDistance(member, rim.loc)
	local eta, how = DefendSplit.Eta(member, rim.loc)
	local dist, used = Rules.PickDist(walk, member:GetCurrentMovementSpeed(), eta, how)
	member._splitEtaLog = member._splitEtaLog or {}
	local rimKey = tostring(rim.lane)
	local last = member._splitEtaLog[rimKey]
	local now = DotaTime()
	if used ~= "walk" and (last == nil or last.how ~= used or now >= last.at) and not Fu.IsMeepoClone(member) then
		member._splitEtaLog[rimKey] = { how = used, at = now + 10 }
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s split-eta lane=%s eta=%.0f how=%s walk=%.0f walkEta=%.0f dist=%.0f",
				now,
				ShortName(member),
				LaneName(rim.lane),
				eta,
				used,
				walk,
				walk / math.max(100, member:GetCurrentMovementSpeed() or 300),
				dist
			)
		)
	elseif used == "walk" and last ~= nil and last.how ~= "walk" then
		member._splitEtaLog[rimKey] = { how = "walk", at = now }
	end
	return dist, used, eta
end

return DefendSplit
