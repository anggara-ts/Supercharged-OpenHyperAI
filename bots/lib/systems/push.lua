-- Push desire and which lane the team should push.
local function arrayFilter(self, callback, thisArg)
	local result = {}
	local count = 0
	for i = 1, #self do
		if callback(thisArg, self[i], i - 1, self) then
			count = count + 1
			result[count] = self[i]
		end
	end
	return result
end
local function stringIncludes(self, searchString, position)
	if not position then
		position = 1
	else
		position = position + 1
	end
	local foundIndex = string.find(self, searchString, position, true)
	return foundIndex ~= nil
end
local function arraySome(self, callback, thisArg)
	for i = 1, #self do
		if callback(thisArg, self[i], i - 1, self) then
			return true
		end
	end
	return false
end
local Push = {}
-- Perf.Step (#543): names the steps of the push desire in [SHy-PERFALL] kind=detail.
Push.Step = require(GetScriptDirectory() .. "/lib/systems/perf").Step
local refreshThreatState, getGameState, getLocationState, getUnitState, discountLaneCost, getLaneTargetBuilding, enemyAncient, lastThreatTick, teamPushLane, enemyHeroesAtAncient, enemyHeroesOnHighGround, laneFrontHasEnemies, wasDefendPinged, recentDefendTime, maxPushDesire, lockedPushLane, lockedPushLaneUntil, cohesionBoosts, pushAfterDefendUntil, lastDefendDesire, pushAfterDefendSeconds, stateCacheSeconds, gameStateCache, locationStateCache, unitStateCache, ancientThreatRadius, laneTargetCache
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local Barracks = Dota.Barracks
local BotMode = Dota.BotMode
local BotModeDesire = Dota.BotModeDesire
local DamageType = Dota.DamageType
local Lane = Dota.Lane
local Team = Dota.Team
local Tower = Dota.Tower
local UnitType = Dota.UnitType
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local isValidUnit = Utils.IsValidUnit
local getLocationToLocationDistance = Utils.GetLocationToLocationDistance
local radiantFountainTpPoint = Utils.RadiantFountainTpPoint
local direFountainTpPoint = Utils.DireFountainTpPoint
local Cache = require(GetScriptDirectory() .. "/lib/systems/cache")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local HgMany = require(GetScriptDirectory() .. "/lib/systems/hg_many")
local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
-- Our base is being hit. A fresh kill must not pull the team away from it, since
-- defend desire tops out at 0.6 and the kill floor is 0.91 or 0.99.
local BASE_CREEP_RADIUS = 1600
local baseThreat = { exposed = false, why = "" }
-- Our Ancient's HP per team, and when it last went down (#12 / #196, game 068 52:00-52:30: a regenerating Ancient at
-- 60% with nothing at our base counted as a threat and kept pushers home). The Ancient counts while it lost HP in the
-- last 3s, not for being under 95%.
local ancientHpByTeam = {}
local function AncientLosingHp(ancient)
	local team = GetTeam()
	local now = DotaTime()
	local hp = ancient:GetHealth()
	local track = ancientHpByTeam[team]
	if track == nil then
		track = { hp = hp, lostAt = -999 }
		ancientHpByTeam[team] = track
	end
	if hp < track.hp then
		track.lostAt = now
	end
	track.hp = hp
	return now - track.lostAt <= 3
end
local function ReadBaseThreat(ancient, heroesAtAncient, heroesOnHG)
	local threat = { exposed = false, why = "", creeps = 0, ancHP = 1 }
	if ancient == nil or not ancient:IsAlive() then
		return threat
	end
	threat.ancHP = ancient:GetHealth() / math.max(1, ancient:GetMaxHealth())
	threat.ancLosing = AncientLosingHp(ancient)
	local loc = ancient:GetLocation()
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if unit ~= nil and unit:IsAlive() and GetUnitToLocationDistance(unit, loc) <= BASE_CREEP_RADIUS then
			threat.creeps = threat.creeps + 1
		end
	end
	local why = {}
	if (heroesAtAncient or 0) >= 1 then
		why[#why + 1] = "heroes=" .. heroesAtAncient
	end
	if (heroesOnHG or 0) >= 1 then
		why[#why + 1] = "hg=" .. heroesOnHG
	end
	if threat.ancLosing then
		why[#why + 1] = string.format("anc=%.2f-losing", threat.ancHP)
	end
	if threat.creeps >= 2 then
		why[#why + 1] = "creeps=" .. threat.creeps
	end
	threat.exposed = #why > 0
	threat.why = table.concat(why, ",")
	threat.heroes = (heroesAtAncient or 0) + (heroesOnHG or 0)
	return threat
end
-- Creeps only (no enemy hero at the Ancient or on high ground): only the allies closest to the
-- Ancient stay for it, 1 (2 with 8+ creeps or the Ancient losing HP); the rest may take the kill
-- push. Game 018: after Radiant lost barracks, super creeps kept 2+ creeps near the Ancient most
-- of the time, so all five held 75 kill windows (54:55: Gyrocopter, Techies and Warlock dead,
-- held for 4 creeps) and Dire lost no building after 47:28 while Radiant had 22 kills to 8.
local function MustStayForBase(bot)
	if not baseThreat.exposed then
		return false
	end
	if (baseThreat.heroes or 0) >= 1 then
		-- A small threat in a long dead3 window keeps only the hero sent to it (Push.SmallThreatRead, game 138 74:02).
		return not Push.SmallThreatKept() or Push.SmallThreatSent(bot)
	end
	local ancient = GetAncient(GetTeam())
	if ancient == nil then
		return true
	end
	local keep = ((baseThreat.creeps or 0) >= 8 or baseThreat.ancLosing) and 2 or 1
	local myDist = GetUnitToUnitDistance(bot, ancient)
	local closer = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= nil
			and ally ~= bot
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(ally, ancient) < myDist
		then
			closer = closer + 1
		end
	end
	return closer < keep
end
local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
-- The Glyph wait's spots on the lane (#402).
local GlyphLaneRules = require(GetScriptDirectory() .. "/lib/systems/glyph_lane_rules")
-- Advantage window (#12, PushRules.Advantage): one state for the team (all its bots share this module), read at
-- most every 0.5s, kept per team (both teams' bots may share this module). A start and an end line once per change.
local advantageByTeam = {}
local function ShortHeroName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
-- A building on their high ground: a tier 3 or 4 tower, a barracks or the Ancient (any building that is not a tower).
function Push.IsHighGroundTarget(unit)
	local tier = PushRules.TowerTier(unit:GetUnitName())
	return tier == nil or tier >= 3
end
-- An Aegis-only window up their high ground (PushRules.AegisHighGroundSkip, game 106 fix A.3). The target: the running
-- window's, else (before it picks) every lane's next target. Ready: every hero of ours alive, at
-- PushRules.AEGIS_HG_READY_HP or more, and within PushRules.AEGIS_HG_GROUP of the group's centre. Returns the window's
-- desire and why: unchanged, or nil and "aegis-hg". Line (per team, when a skip starts):
-- [SHy-PUSH] advantage-target-skip why=aegis-hg target= ready= alive= low= far=.
function Push.AegisHighGroundRead(advantage, desire, why, dead)
	-- A window that passed with everyone ready keeps the pass until it ends (no close when one hero dips under half HP
	-- or steps away, no reopen and lane re-pick as HP hovers).
	if advantage.desire == nil then
		advantage.aegisHgPass = nil
	elseif advantage.aegisHgPass then
		return desire, why
	end
	local target, targetHg = nil, false
	local running = advantage.laneTarget
	if advantage.desire ~= nil and running ~= nil and not running:IsNull() and running:IsAlive() then
		target, targetHg = running, Push.IsHighGroundTarget(running)
	else
		targetHg = true
		for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
			local building = getLaneTargetBuilding(lane)
			if building ~= nil and not building:IsNull() and building:IsAlive() then
				target = target or building
				if not Push.IsHighGroundTarget(building) then
					targetHg = false
				end
			end
		end
	end
	local members, alive, low, far = {}, 0, 0, 0
	local cx, cy = 0, 0
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() then
			alive = alive + 1
			members[#members + 1] = member
			local loc = member:GetLocation()
			cx, cy = cx + loc.x, cy + loc.y
			if Fu.GetHP(member) < PushRules.AEGIS_HG_READY_HP then
				low = low + 1
			end
		end
	end
	if alive > 0 then
		cx, cy = cx / alive, cy / alive
		for _, member in ipairs(members) do
			local loc = member:GetLocation()
			if math.sqrt((loc.x - cx) ^ 2 + (loc.y - cy) ^ 2) > PushRules.AEGIS_HG_GROUP then
				far = far + 1
			end
		end
	end
	local allReady = alive > 0 and alive == #(GetTeamPlayers(GetTeam()) or {}) and low == 0 and far == 0
	local skip = PushRules.AegisHighGroundSkip({
		why = why,
		dead = dead,
		targetHg = targetHg,
		allReady = allReady,
		held = advantage.aegisHgHeld,
	})
	if not skip then
		advantage.aegisHgHeld = nil
		-- Latched once the window runs on a high-ground target with everyone ready.
		if advantage.desire ~= nil and targetHg and allReady then
			advantage.aegisHgPass = true
		end
		return desire, why
	end
	if not advantage.aegisHgHeld then
		advantage.aegisHgHeld = true
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s advantage-target-skip why=aegis-hg target=%s ready=%s alive=%d low=%d far=%d",
				DotaTime(),
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				target ~= nil and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-",
				tostring(allReady),
				alive,
				low,
				far
			)
		)
	end
	return nil, "aegis-hg"
end
-- A dead2 / dead3 window's high-ground gate (#12, game 122 fix; PushRules.DeadWindowTarget). The group: every hero of
-- ours alive (location, move speed), their average and lowest HP and how many stand more than
-- PushRules.AEGIS_HG_GROUP from their centre. Once per frame per team.
Push.deadHgGroupCache = {}
function Push.DeadHgGroup()
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.deadHgGroupCache[team]
	if cache ~= nil and cache.at == now then
		return cache
	end
	local members, hpSum, minHp, cx, cy = {}, 0, 1, 0, 0
	for slot = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() then
			local loc = member:GetLocation()
			local hp = Fu.GetHP(member)
			members[#members + 1] = { x = loc.x, y = loc.y, speed = member:GetCurrentMovementSpeed(), hp = hp }
			hpSum, minHp = hpSum + hp, math.min(minHp, hp)
			cx, cy = cx + loc.x, cy + loc.y
		end
	end
	local alive, far = #members, 0
	if alive > 0 then
		cx, cy = cx / alive, cy / alive
		for _, member in ipairs(members) do
			if math.sqrt((member.x - cx) ^ 2 + (member.y - cy) ^ 2) > PushRules.AEGIS_HG_GROUP then
				far = far + 1
			end
		end
	end
	cache = {
		at = now,
		members = members,
		alive = alive,
		avgHp = alive > 0 and hpSum / alive or 0,
		minHp = alive > 0 and minHp or 0,
		far = far,
		x = cx,
		y = cy,
	}
	Push.deadHgGroupCache[team] = cache
	return cache
end
-- One target through the gate: go, why, eta, here. With no enemy T4 standing the Ancient is open and the window closes
-- the game (game 104 fix 4, Push.WindowFortNoT4): not gated. `adv` (the team's window, optional): its enemy heroes
-- alive, first respawn and restart, for the heroes already at the target (PushRules.HereGoes, #324 live game 7132d75);
-- here: PushRules.HereGroup of the target.
function Push.DeadHgTarget(group, target, why, respawnLeft, adv)
	local location = target:GetLocation()
	local eta = PushRules.GroupEta(group.members, location.x, location.y)
	local here = PushRules.HereGroup(group.members, location.x, location.y)
	-- The team's damage over 5s from the base-first estimate when it is fresh and not a raw read (Push.BaseFirstFit), else
	-- unknown.
	local baseFirst = Push.baseFirstCache ~= nil and Push.baseFirstCache[GetTeam()] or nil
	local dmg5s = baseFirst ~= nil
			and DotaTime() - (baseFirst.at or -999) <= Push.BASE_FIRST_T4_FRESH
			and baseFirst.src ~= "estimate-raw"
			and baseFirst.dmg5s
		or nil
	local go, gateWhy = PushRules.DeadWindowTarget({
		why = why,
		targetHg = Push.IsHighGroundTarget(target) and Push.EnemyT4Standing(),
		alive = group.alive,
		avgHp = group.avgHp,
		minHp = group.minHp,
		far = group.far,
		eta = eta,
		respawnLeft = respawnLeft,
		here = here,
		need = PushRules.FallSeconds(target:GetHealth(), dmg5s),
		enemiesAlive = adv ~= nil and adv.enemiesAlive or nil,
		firstLeft = adv ~= nil and adv.firstLeft or nil,
		restartKept = adv ~= nil and adv.restartTarget ~= nil and adv.restartTarget == target,
	})
	return go, gateWhy, eta, here
end
-- Every lane's next building through the gate: { [lane] = { go =, why =, target =, eta =, dist =, here = } } (dist: from
-- the group's centre; here: our heroes at it). `skip`: a building left out (the target that just failed). `adv`: as for
-- Push.DeadHgTarget.
function Push.DeadHgLanes(group, why, respawnLeft, skip, adv)
	local lanes = {}
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local building = getLaneTargetBuilding(lane)
		if Push.IsBuildingStanding(building) and building ~= skip then
			local go, gateWhy, eta, here = Push.DeadHgTarget(group, building, why, respawnLeft, adv)
			local location = building:GetLocation()
			lanes[lane] = {
				go = go,
				why = gateWhy,
				target = building,
				eta = eta,
				dist = math.sqrt((location.x - group.x) ^ 2 + (location.y - group.y) ^ 2),
				here = here.n,
			}
		end
	end
	return lanes
end
-- Line (per team): [SHy-PUSH] advantage-skip why=hg-not-ready|short-window target= to= lane= window= left= eta= need=
-- alive= avgHp= minHp= far=. to=-: no window; to=<building>: the window runs on that (outer) building instead.
function Push.LogDeadHgSkip(skipWhy, target, to, lane, window, respawnLeft, eta, group)
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s advantage-skip why=%s target=%s to=%s lane=%s window=%s left=%s eta=%.0f need=%.0f alive=%d avgHp=%.2f minHp=%.2f far=%d",
			DotaTime(),
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			skipWhy,
			target ~= nil and not target:IsNull() and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-",
			to ~= nil and not to:IsNull() and (string.gsub(to:GetUnitName(), "npc_dota_", "")) or "-",
			tostring(lane or "-"),
			tostring(window),
			respawnLeft ~= nil and string.format("%.0f", respawnLeft) or "-",
			eta or 0,
			(eta or 0) + PushRules.DEAD_HG_TOWER_TIME,
			group.alive,
			group.avgHp,
			group.minHp,
			group.far
		)
	)
end
-- Before a dead2 / dead3 window opens (ReadAdvantage): no window when no lane's next building goes (a high-ground
-- target not ready or too short, and no standing outer tower). A running window is checked per target in WindowLane
-- (Push.DeadHgWindowCheck), which asks here for its end (advantage.deadHgEnd) when nothing goes. A skip is held for
-- PushRules.DEAD_HG_RECHECK seconds after such an end (no start / end every read), and logged once per reason.
-- Returns the window's desire and why: unchanged, or nil and "hg-not-ready" / "short-window".
function Push.DeadHgRead(advantage, desire, why, respawnLeft)
	if desire == nil or not PushRules.IsDeadWindow(why) then
		advantage.deadHgHeld, advantage.deadHgEnd = nil, nil
		return desire, why
	end
	local now = DotaTime()
	if advantage.desire ~= nil then
		local endWhy = advantage.deadHgEnd
		if endWhy == nil then
			return desire, why
		end
		advantage.deadHgEnd = nil
		advantage.deadHgHeld = { why = endWhy, at = now, ended = true }
		return nil, endWhy
	end
	local held = advantage.deadHgHeld
	if held ~= nil and held.ended and now - held.at < PushRules.DEAD_HG_RECHECK then
		return nil, held.why
	end
	local group = Push.DeadHgGroup()
	local lanes = Push.DeadHgLanes(group, why, respawnLeft, nil, advantage)
	if PushRules.DeadWindowLane(lanes) ~= nil then
		advantage.deadHgHeld = nil
		return desire, why
	end
	-- Nothing goes: the reason (and target) of the nearest lane.
	local first = nil
	for lane = 1, 3 do
		local info = lanes[lane]
		if info ~= nil and (first == nil or info.dist < first.dist) then
			first = info
			first.lane = lane
		end
	end
	local skipWhy = first ~= nil and first.why or "hg-not-ready"
	if held == nil or held.why ~= skipWhy then
		Push.LogDeadHgSkip(
			skipWhy,
			first ~= nil and first.target or nil,
			nil,
			first ~= nil and first.lane or nil,
			why,
			respawnLeft,
			first ~= nil and first.eta or 0,
			group
		)
	end
	advantage.deadHgHeld = { why = skipWhy, at = now, ended = held ~= nil and held.ended or nil }
	return nil, skipWhy
end
function Push.IsDeadHgSkip(why)
	return why == "hg-not-ready" or why == "short-window"
end
-- A running dead2 / dead3 window's target (WindowLane, after every pick and target change): a tier 3+ target the gate
-- does not pass is swapped for the nearest lane building that goes (an outer tower), or the window ends at the next read
-- (advantage.deadHgEnd). A pass on a high-ground target is kept for the rest of the window (no end as HP or the respawn
-- clock moves). A human's push order (why=ping) is not gated. Lines: advantage-skip (above), window-lane why=hg-gate
-- on a swap (Push.LogWindowLane), and once per window
-- [SHy-PUSH] advantage-hg-go target= window= left= eta= need= alive= avgHp= minHp= far= why=ready|here here= firstLeft=
-- (eta through far: the group the gate judged, the team or for why=here the heroes at the target).
-- A long window (PushRules.IsLongWindow, #324 live game 7132d75) looks for the lane whose target the heroes already
-- there can take (PushRules.LongWindowLane) every PushRules.LONG_WINDOW_RECHECK seconds until the window has a pass,
-- also when its target was checked or swapped before; that lane wins over another lane's outer tower (window-lane
-- why=long-window). `bot` (optional) names the line's from=.
function Push.DeadHgWindowCheck(adv, bot)
	if adv.desire == nil or adv.deadHgPass then
		return
	end
	local target = adv.laneTarget
	local long = PushRules.IsLongWindow(adv.enemiesAlive, adv.firstLeft)
	local key = long and "long" or "-"
	-- A target taken while the window was not a dead one (a wipe, the Aegis) keeps going when its why turns dead2 /
	-- dead3 (a respawn after a wipe, two kills in an Aegis push): only a fresh dead window or its re-pick is gated.
	if not PushRules.IsDeadWindow(adv.why) then
		adv.deadHgChecked, adv.deadHgKey = target, key
		return
	end
	if not Push.IsBuildingStanding(target) then
		return
	end
	local group = nil
	local now = DotaTime()
	if long and now >= (adv.longLaneAt or -999) then
		adv.longLaneAt = now + PushRules.LONG_WINDOW_RECHECK
		group = Push.DeadHgGroup()
		local lanes = Push.DeadHgLanes(group, adv.why, adv.deadHgLeft, nil, adv)
		local pick, pickWhy = PushRules.LongWindowLane({ lanes = lanes, current = adv.lane })
		if pick ~= nil and pick ~= adv.lane then
			local was = adv.lane
			adv.lane, adv.laneTarget, adv.baseFirstTarget = pick, lanes[pick].target, nil
			adv.deadHgChecked, adv.deadHgKey, adv.deadHgPass = adv.laneTarget, key, true
			Push.LogWindowLane(adv, was, pickWhy, bot)
			return
		end
	end
	if adv.deadHgChecked == target and adv.deadHgKey == key then
		return
	end
	adv.deadHgChecked, adv.deadHgKey = target, key
	group = group or Push.DeadHgGroup()
	local go, gateWhy, eta, here = Push.DeadHgTarget(group, target, adv.why, adv.deadHgLeft, adv)
	if go then
		if gateWhy == "ready" or gateWhy == "here" then
			adv.deadHgPass = true
			-- The group the gate judged: the team, or for why=here the heroes at the target (PushRules.HereGoes: the
			-- ready ones in a long window).
			local hereJudged = long and here.ready or here
			local judged = gateWhy == "here"
					and {
						alive = hereJudged.n,
						avgHp = hereJudged.avgHp,
						minHp = hereJudged.minHp,
						far = 0,
						eta = hereJudged.eta,
					}
				or { alive = group.alive, avgHp = group.avgHp, minHp = group.minHp, far = group.far, eta = eta }
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s advantage-hg-go target=%s window=%s left=%s eta=%.0f need=%.0f alive=%d avgHp=%.2f minHp=%.2f far=%d why=%s here=%d firstLeft=%s",
					DotaTime(),
					GetTeam() == TEAM_DIRE and "dire" or "radiant",
					(string.gsub(target:GetUnitName(), "npc_dota_", "")),
					tostring(adv.why),
					adv.deadHgLeft ~= nil and string.format("%.0f", adv.deadHgLeft) or "-",
					judged.eta,
					judged.eta + PushRules.DEAD_HG_TOWER_TIME,
					judged.alive,
					judged.avgHp,
					judged.minHp,
					judged.far,
					gateWhy,
					here.n,
					adv.firstLeft ~= nil and string.format("%.0f", adv.firstLeft) or "-"
				)
			)
		end
		return
	end
	local lanes = Push.DeadHgLanes(group, adv.why, adv.deadHgLeft, target, adv)
	local pick = PushRules.DeadWindowLane(lanes)
	local to = pick ~= nil and lanes[pick].target or nil
	Push.LogDeadHgSkip(gateWhy, target, to, pick or adv.lane, adv.why, adv.deadHgLeft, eta, group)
	if pick == nil then
		adv.deadHgEnd = gateWhy
		return
	end
	local was = adv.lane
	adv.lane, adv.laneTarget, adv.baseFirstTarget = pick, to, nil
	adv.deadHgChecked = to
	Push.LogWindowLane(adv, was, "hg-gate", bot)
end
-- Would the gate refuse this target for the running window (base-first's T4, Push.WindowBaseFirstT4)?
function Push.DeadHgRefuses(adv, target)
	if adv == nil or adv.deadHgPass or not PushRules.IsDeadWindow(adv.why) or not Push.IsBuildingStanding(target) then
		return false
	end
	local go = Push.DeadHgTarget(Push.DeadHgGroup(), target, adv.why, adv.deadHgLeft, adv)
	return not go
end
-- The window's lane changed (#324 live game 7132d75: the gate's swap at t=3865 printed no window-lane line). One line
-- per change, from WindowLane and everything it calls. why: pick|ping|target-down|strength|aegis-strength (the pick),
-- restart-kept|restart-repick (a window that started again, PushRules.WindowRestart), hg-gate (the high-ground gate's
-- swap), long-window (PushRules.LongWindowLane), t4-end:<why> / t4-route:<why> (the T4 window). Line:
-- [SHy-PUSH] window-lane lane= why= was= window= target= alive= firstLeft= from=.
function Push.LogWindowLane(adv, was, why, bot)
	if adv.lane == was or bot ~= nil and Fu.IsMeepoClone(bot) then
		return
	end
	local target = adv.laneTarget
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s window-lane lane=%s why=%s was=%s window=%s target=%s alive=%s firstLeft=%s from=%s",
			DotaTime(),
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			tostring(adv.lane),
			tostring(why),
			tostring(was or "-"),
			tostring(adv.why),
			target ~= nil and not target:IsNull() and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-",
			tostring(adv.enemiesAlive or "-"),
			adv.firstLeft ~= nil and string.format("%.0f", adv.firstLeft) or "-",
			bot ~= nil and ShortHeroName(bot) or "-"
		)
	)
end
-- The Aegis window's losing-fight exit (PushRules.LosingFight, #12, maintainer decision 2026-12-13; game 133 t=2194-2304).
-- Read from ReadAdvantage while a window with an Aegis reason runs: when the group (our living heroes that pushed in it)
-- is losing and no enemy hero died in the last 5s, the window ends (why=losing-fight) and the Aegis reason stays off
-- until this Aegis is gone, so the end walk (Push.WindowEndWithdrawTick, without its stays) takes the whole group home.
-- Returns desire, why: nil, "losing-fight" on the exit, else unchanged. Line (once per window):
-- [SHy-PUSH] window-end why=losing-fight hurt= avgHp= lastEnemyDeath= group=.
function Push.AegisLosingFight(advantage, bot, desire, why, now)
	if
		desire == nil
		or advantage.desire == nil
		or advantage.startAt == nil
		or not string.find(tostring(why), "aegis", 1, true)
	then
		return desire, why
	end
	local hps, names = {}, {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and member:IsAlive()
			and not Fu.IsMeepoClone(member)
			and (member._windowPushAt or -999) >= advantage.startAt
		then
			hps[#hps + 1] = Fu.GetHP(member)
			names[#names + 1] = ShortHeroName(member)
		end
	end
	local deathAge = advantage.lastEnemyDeathAt ~= nil and now - advantage.lastEnemyDeathAt or nil
	local losing, hurt, average = PushRules.LosingFight(hps, deathAge)
	if not losing then
		return desire, why
	end
	advantage.aegisLosing = true
	if bot ~= nil and not Fu.IsMeepoClone(bot) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end why=losing-fight hurt=%d avgHp=%.2f lastEnemyDeath=%s group=%s",
				now,
				ShortHeroName(bot),
				hurt,
				average,
				deathAge ~= nil and string.format("%.0f", deathAge) or "-",
				table.concat(names, ",")
			)
		)
	end
	return nil, "losing-fight"
end
local function ReadAdvantage(gameState, bot)
	local now = DotaTime()
	local team = GetTeam()
	advantageByTeam[team] = advantageByTeam[team] or { at = -999, desire = nil, why = "none" }
	local advantage = advantageByTeam[team]
	if now - advantage.at < 0.5 then
		return advantage
	end
	advantage.at = now
	local dead, deadLong, minLeft, names = KillWindow.DeadCounts()
	-- Our high ground (maintainer: "as long as our base is not being pushed"): enemy heroes on it or at the Ancient
	-- (ReadBaseThreat), or enemy creeps there: 2+ at the Ancient or a wave at a T3 / barracks (Utils.BaseUnderCreeps,
	-- the `hgcreeps=` of the [SHy-DEFEND] line).
	local baseHeroes = baseThreat.heroes or 0
	-- One enemy hero on our high ground in a long dead3 window is answered by one hero, not by ending the window
	-- (Push.SmallThreatRead, PushRules.SmallBaseThreat; game 138 74:02). Its creeps then count as creeps alone.
	local small = nil
	if baseHeroes >= 1 then
		small = Push.SmallThreatRead(advantage, dead, minLeft, now)
	else
		advantage.small = nil
	end
	local baseCreeps = (baseHeroes == 0 or small ~= nil) and Utils.BaseUnderCreeps(bot) or false
	-- Creeps alone don't end a running window while our Ancient is healthy (game 104 fix 5; PushRules.BaseCreepsEnd), nor
	-- block one from starting in a long dead window (PushRules.LongDead, game 138 74:07-75:06).
	local creepsThere = baseCreeps
	if baseCreeps and not Push.BaseCreepsEnd(advantage.desire ~= nil, now, PushRules.LongDead(dead, minLeft)) then
		baseCreeps = false
	end
	-- Nor while a defender is on them and no enemy hero is at our base (PushRules.BaseCreepsDefended, #405 game 256). Read
	-- whenever they are there in a running window: the defend-ping gate needs it with a healthy Ancient too.
	if
		creepsThere
		and baseHeroes == 0
		and advantage.desire ~= nil
		and Push.BaseCreepsDefendedRead(advantage, now, baseCreeps)
	then
		baseCreeps = false
	end
	local baseHit = baseHeroes >= 1 and small == nil or baseCreeps
	-- The Aegis read flickers while its holder reincarnates (#324 game 100 t=3112-3115: four advantage-end
	-- why=aegis-gone / advantage-start pairs while Dark Willow's Aegis was in use, each start re-picked the window lane);
	-- held for PushRules.AEGIS_GRACE seconds after it was last seen (PushRules.AegisHeld).
	if gameState.hasAegis == true then
		advantage.aegisSeenAt = now
	end
	local aegisHeld = PushRules.AegisHeld(gameState.hasAegis == true, now, advantage.aegisSeenAt)
	-- The losing-fight exit's latch (Push.AegisLosingFight): no Aegis window again while this Aegis lasts. The last enemy
	-- death: one more of theirs dead, or one fewer alive, since the last read.
	if not aegisHeld then
		advantage.aegisLosing = nil
	end
	local enemiesAliveNow = gameState.aliveEnemyCount or 5
	if dead > (advantage.prevDead or 0) or enemiesAliveNow < (advantage.prevEnemiesAlive or 5) then
		advantage.lastEnemyDeathAt = now
	end
	advantage.prevDead, advantage.prevEnemiesAlive = dead, enemiesAliveNow
	local input = {
		aegis = aegisHeld and not advantage.aegisLosing,
		alliesAlive = gameState.aliveAllyCount or 0,
		enemiesAlive = gameState.aliveEnemyCount or 5,
		dead = dead,
		deadLong = deadLong,
		baseThreat = baseHit,
		now = now,
		-- Players on the enemy team (dead heroes included; an alive or visible count reads 0 in a real wipe).
		enemyHeroes = #(GetTeamPlayers(GetOpposingTeam()) or {}),
	}
	local desire, why = PushRules.Advantage(input)
	-- An Aegis-only window does not go up their high ground (Push.AegisHighGroundRead, game 106 fix A.3).
	if why == "aegis" then
		desire, why = Push.AegisHighGroundRead(advantage, desire, why, dead)
	else
		advantage.aegisHgHeld, advantage.aegisHgPass = nil, nil
	end
	-- A dead2 / dead3 window up their high ground needs a ready team and the time (Push.DeadHgRead, game 122 fix): the
	-- time while 2+ of theirs stay dead (KillWindow.NthLongestLeft), not the first respawn.
	advantage.deadHgLeft = KillWindow.NthLongestLeft(2)
	-- The long-window read (PushRules.IsLongWindow, #324 live game 7132d75): enemy heroes alive and the first respawn.
	advantage.enemiesAlive, advantage.firstLeft = input.enemiesAlive, minLeft
	desire, why = Push.DeadHgRead(advantage, desire, why, advantage.deadHgLeft)
	if desire ~= nil then
		advantage.keeping = nil
	elseif advantage.desire ~= nil and why ~= "aegis-hg" and not Push.IsDeadHgSkip(why) then
		-- A running window stays after a respawn while we are 2+ up next to their open Ancient (Push.AdvantageKeep).
		desire, why = Push.AdvantageKeep(advantage, input, why)
	end
	desire, why = Push.AegisLosingFight(advantage, bot, desire, why, now)
	local was = advantage.desire
	if (desire ~= nil) ~= (was ~= nil) then
		-- A new window (or its end) frees the window's lane lock (WindowLane). An end keeps the lane for a window that
		-- starts again (PushRules.WindowRestart, WindowLane why=restart-kept).
		if desire == nil and advantage.lane ~= nil then
			advantage.lastLane, advantage.lastLaneTarget, advantage.endedAt = advantage.lane, advantage.laneTarget, now
		end
		-- Every end, with or without a lane: the window-end withdraw (Push.WindowEndWithdrawTick, game 131 fix).
		if desire == nil then
			advantage.windowEndAt, advantage.windowEndStartAt = now, advantage.startAt
		else
			-- A new window: the strength push's window-end hold is off (StrengthPush.NoteWindowEnd, game 213 fix).
			Push.NoteStrengthWindowEnd(nil, "start")
		end
		advantage.startAt = desire ~= nil and now or nil
		advantage.lane, advantage.laneTarget, advantage.baseFirstTarget = nil, nil, nil
		advantage.reach = nil
		advantage.t4End = nil
		advantage.deadHgChecked, advantage.deadHgPass, advantage.deadHgKey = nil, nil, nil
		advantage.restartTarget, advantage.longLaneAt = nil, nil
		local endWhy = why
		if desire == nil then
			endWhy = PushRules.WindowEndReason({
				base = baseHit,
				why = why,
				hgSkip = Push.IsDeadHgSkip(why),
				was = advantage.why,
				aegisHeld = aegisHeld,
				ourDeaths = PushRules.AdvantageLostToOurDeaths(input, #(GetTeamPlayers(GetTeam()) or {})),
				buyback = KillWindow.Tick().buyback,
			})
		end
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s advantage-%s why=%s dead=%d deadLong=%d respawnLeft=%s aegis=%s alive=%d/%d desire=%.2f baseHeroes=%d baseCreeps=%s",
				now,
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				desire ~= nil and "start" or "end",
				desire ~= nil and why or endWhy,
				dead,
				deadLong,
				minLeft ~= nil and string.format("%.0f", minLeft) or "-",
				tostring(aegisHeld),
				gameState.aliveAllyCount or 0,
				gameState.aliveEnemyCount or 0,
				desire or 0,
				baseHeroes,
				tostring(baseCreeps)
			)
		)
		if desire == nil then
			advantage.windowEndWhy = endWhy
			Push.WipeRoshSafe(Push.WipeVsRoshanEnd, advantage, endWhy, now)
			-- No new strength window while the window-end walk runs (StrengthPush.NoteWindowEnd, game 213 fix).
			Push.NoteStrengthWindowEnd(now, endWhy)
		end
	end
	-- The small-threat answer lasts only while a window runs (Push.SmallThreatLog prints it on change).
	if desire == nil then
		advantage.small = nil
	elseif advantage.small ~= nil then
		Push.SmallThreatLog(advantage.small, baseHeroes, dead, minLeft, now)
	end
	advantage.desire = desire
	advantage.why = why
	advantage.dead = dead
	advantage.deadLong = deadLong
	advantage.minLeft = minLeft
	advantage.names = names
	return advantage
end
-- A small base threat in a long dead3 window (#12, game 138 74:02; PushRules.SmallBaseThreat). Read from ReadAdvantage
-- when baseThreat counts an enemy hero. baseThreat.heroes adds the Ancient count to the high-ground count (one hero at
-- the Ancient reads 2) and the high-ground count is a per-building maximum (two heroes at two T3s read 1), so the enemy
-- heroes are counted here once each: within 1600 of our T3s, barracks or Ancient (Utils.CountEnemyHeroesOnHighGround's
-- buildings and radius) or within ancientThreatRadius of the Ancient. Kept: advantage.small = { sent =, sentName =,
-- pick =, heroes =, loc = } (who answers: PushRules.SmallThreatSend, among our bots), returned; else advantage.small =
-- nil, nil.
function Push.SmallThreatHeroes(team)
	local ancient = GetAncient(team)
	local spots = {}
	for _, towerId in ipairs({ Tower.Top3, Tower.Mid3, Tower.Bot3 }) do
		local tower = GetTower(team, towerId)
		if Utils.IsValidBuilding(tower) then
			spots[#spots + 1] = { loc = tower:GetLocation(), radius = 1600 }
		end
	end
	for id = Barracks.TopMelee, Barracks.BotRanged do
		local barracks = GetBarracks(team, id)
		if Utils.IsValidBuilding(barracks) then
			spots[#spots + 1] = { loc = barracks:GetLocation(), radius = 1600 }
		end
	end
	if ancient ~= nil and ancient:IsAlive() then
		spots[#spots + 1] = { loc = ancient:GetLocation(), radius = math.max(1600, ancientThreatRadius or 0) }
	end
	local count, firstLoc = 0, nil
	for _, hero in pairs(GetUnitList(UnitType.EnemyHeroes) or {}) do
		if Utils.IsValidHero(hero) and not hero:IsIllusion() then
			for _, spot in ipairs(spots) do
				if GetUnitToLocationDistance(hero, spot.loc) <= spot.radius then
					count = count + 1
					firstLoc = firstLoc or hero:GetLocation()
					break
				end
			end
		end
	end
	return count, firstLoc
end
function Push.SmallThreatRead(advantage, dead, minLeft, now)
	local team = GetTeam()
	local heroes, threatLoc = Push.SmallThreatHeroes(team)
	local keep = PushRules.SmallBaseThreat({
		heroes = heroes,
		atAncient = enemyHeroesAtAncient or 0,
		dead = dead,
		minLeft = minLeft,
	})
	if not keep then
		advantage.small = nil
		return nil
	end
	local small = advantage.small or {}
	small.heroes, small.at = heroes, now
	small.loc = threatLoc or small.loc
	local cands, names = {}, {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and member:IsAlive()
			and not member:IsIllusion()
			and not Fu.IsMeepoClone(member)
			and IsPlayerBot(member:GetPlayerID())
		then
			local id = member:GetPlayerID()
			cands[#cands + 1] = {
				id = id,
				dist = small.loc ~= nil and GetUnitToLocationDistance(member, small.loc) or math.huge,
				defending = Fu.IsDefending(member),
			}
			names[id] = ShortHeroName(member)
		end
	end
	-- Only illusions seen (no hero location): nobody is sent.
	if small.loc ~= nil then
		small.sent, small.pick = PushRules.SmallThreatSend(cands, small.sent)
	else
		small.sent, small.pick = nil, "no-hero"
	end
	small.sentName = small.sent ~= nil and names[small.sent] or nil
	advantage.small = small
	return small
end
-- The running window's small-threat answer (advantage.small), read within the last 2s: is one kept, and is it this bot?
function Push.SmallThreatKept(team)
	local advantage = advantageByTeam[team or GetTeam()]
	return advantage ~= nil
		and advantage.desire ~= nil
		and advantage.small ~= nil
		and DotaTime() - (advantage.at or -999) <= 2
end
function Push.SmallThreatSent(bot)
	if not Push.SmallThreatKept() then
		return false
	end
	return advantageByTeam[GetTeam()].small.sent == bot:GetPlayerID()
end
-- [SHy-PUSH] advantage-keep why=small-threat (per team, on a new answer or hero count, repeated every 10s).
function Push.SmallThreatLog(small, baseHeroes, dead, minLeft, now)
	local key = tostring(small.sent) .. "|" .. tostring(small.heroes)
	if key == small.logKey and now < (small.logAt or -999) then
		return
	end
	small.logKey, small.logAt = key, now + 10
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s advantage-keep why=small-threat baseHeroes=%d heroes=%d atAncient=%d dead=%d respawnLeft=%s sent=%s pick=%s",
			now,
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			baseHeroes or 0,
			small.heroes or 0,
			enemyHeroesAtAncient or 0,
			dead or 0,
			minLeft ~= nil and string.format("%.0f", minLeft) or "-",
			tostring(small.sentName or "-"),
			tostring(small.pick or "-")
		)
	)
end
-- Keep the advantage window after a respawn (#12, game 102 t=1835: `advantage-end why=respawn ... alive=5/2` with the
-- Ancient at 0.87; PushRules.AdvantageKeep). Read only when PushRules.Advantage closed a running window. Returns
-- PushRules.ADVANTAGE_KEEP_DESIRE, "keep" while kept, else nil and `why` unchanged. Line (per team, when a keep
-- starts): advantage-keep why=ancient was= alive= anc= near=.
function Push.AdvantageKeep(advantage, input, why)
	local ancient = GetAncient(GetOpposingTeam())
	local ancientOpen = Push.IsBuildingStanding(ancient) and not ancient:IsInvulnerable()
	local near = 0
	if ancientOpen then
		near = #(Fu.GetAlliesNearLoc(ancient:GetLocation(), PushRules.ADVANTAGE_KEEP_RADIUS) or {})
	end
	local keep = PushRules.AdvantageKeep({
		wasOpen = advantage.desire ~= nil,
		alliesAlive = input.alliesAlive,
		enemiesAlive = input.enemiesAlive,
		baseThreat = input.baseThreat,
		ancientOpen = ancientOpen,
		alliesNearAncient = near,
	})
	if not keep then
		advantage.keeping = nil
		return nil, why
	end
	if not advantage.keeping then
		advantage.keeping = true
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s advantage-keep why=ancient was=%s alive=%d/%d anc=%.2f near=%d",
				input.now or DotaTime(),
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				tostring(advantage.why),
				input.alliesAlive or 0,
				input.enemiesAlive or 0,
				ancient:GetHealth() / math.max(1, ancient:GetMaxHealth()),
				near
			)
		)
	end
	return PushRules.ADVANTAGE_KEEP_DESIRE, "keep"
end
-- Do enemy creeps on our high ground end (or block) the advantage window (PushRules.BaseCreepsEnd, game 104 fix 5)?
-- running: a window runs; longDead: a long dead window (PushRules.LongDead). False keeps it: the line [SHy-PUSH]
-- advantage-creeps-kept anc= window= longDead= says so, once per 10s per team.
local creepsKeptLogAt = {}
function Push.BaseCreepsEnd(running, now, longDead)
	local team = GetTeam()
	local ancient = GetAncient(team)
	local ancientHp = ancient ~= nil and ancient:GetHealth() / math.max(1, ancient:GetMaxHealth()) or 0
	if PushRules.BaseCreepsEnd({ running = running, longDead = longDead, ancientHp = ancientHp }) then
		return true
	end
	if now >= (creepsKeptLogAt[team] or -999) then
		creepsKeptLogAt[team] = now + 10
		local adv = advantageByTeam[team] or {}
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s advantage-creeps-kept anc=%.2f window=%s longDead=%s",
				now,
				team == TEAM_DIRE and "dire" or "radiant",
				ancientHp,
				tostring(adv.why),
				tostring(longDead == true)
			)
		)
	end
	return false
end
-- Creeps alone at our base with a defender on them keep a running window (PushRules.BaseCreepsDefended, #405 game 256
-- t=5445). The rims and their bots come from the team's base assignment (DefendSplit.TeamRead, required lazily as
-- roshan_window.lua does). `ending`: the creeps would end the window now (the line prints only then; with a healthy
-- Ancient BaseCreepsEnd keeps it already). A read that is not defended still keeps it for PushRules.CREEPS_DEFENDED_GRACE
-- seconds after the last one that was (why=grace). Line (per team, on a change of the rims, defenders or why, else every
-- 10s): [SHy-PUSH] <team> advantage-keep why=creeps-defended|grace rim=<lane:creeps,...> defender=<names> anc= window=.
-- Sets advantage.creepsDefendedLanes ({ [lane] = true }: the base lanes, for the defend-ping gate).
function Push.BaseCreepsDefendedRead(advantage, now, ending)
	local ok, kept = pcall(Push.BaseCreepsDefendedReadRaw, advantage, now, ending)
	if not ok then
		if not Push.creepsDefendedErrorLogged then
			Push.creepsDefendedErrorLogged = true
			pcall(print, string.format("[SHy-ERROR] t=%.0f push creeps-defended: %s", now, tostring(kept)))
		end
		return false
	end
	return kept == true
end
function Push.BaseCreepsDefendedReadRaw(advantage, now, ending)
	local team = GetTeam()
	local read = require(GetScriptDirectory() .. "/lib/systems/defend_split").TeamRead(team)
	local assignment = type(read) == "table" and read.assignment or nil
	if assignment == nil or not assignment.active then
		return false
	end
	local rims = {}
	for lane, rim in pairs(assignment.rims or {}) do
		rims[#rims + 1] = {
			lane = lane,
			why = rim.why,
			heroes = rim.heroes or 0,
			need = rim.need,
			near = rim.enemyNear or 0,
			assigned = (assignment.count or {})[lane] or 0,
		}
	end
	local defended, readWhy = PushRules.BaseCreepsDefended(0, rims)
	local why = "creeps-defended"
	if defended then
		advantage.creepsDefendedAt = now
	elseif readWhy ~= "heroes" and PushRules.CreepsDefendedGrace(advantage.creepsDefendedAt, now) then
		why = "grace"
	else
		return false
	end
	-- The defend-ping gate of Push.GetPushDesire reads these: a ping from a base lane does not stop the kept window.
	advantage.creepsDefendedLanes = {}
	for _, rim in ipairs(rims) do
		if type(rim.lane) == "number" then
			advantage.creepsDefendedLanes[rim.lane] = true
		end
	end
	advantage.creepsKeptAt = now
	if not ending then
		return true
	end
	table.sort(rims, function(a, b)
		return tostring(a.lane) < tostring(b.lane)
	end)
	local rimParts, names = {}, {}
	for _, rim in ipairs(rims) do
		if rim.near >= 1 then
			rimParts[#rimParts + 1] = string.format("%s:%d", Push.LaneText(rim.lane), rim.near)
		end
	end
	for slot = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and (assignment.assign or {})[member:GetPlayerID()] ~= nil then
			names[#names + 1] = ShortHeroName(member)
		end
	end
	table.sort(names)
	local rimText = #rimParts > 0 and table.concat(rimParts, ",") or "-"
	local defenderText = #names > 0 and table.concat(names, ",") or "-"
	local key = why .. "|" .. rimText .. "|" .. defenderText
	if key ~= advantage.creepsDefendedKey or now >= (advantage.creepsDefendedLogAt or -999) then
		advantage.creepsDefendedKey, advantage.creepsDefendedLogAt = key, now + 10
		local ancient = GetAncient(team)
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s advantage-keep why=%s rim=%s defender=%s anc=%.2f window=%s",
				now,
				team == TEAM_DIRE and "dire" or "radiant",
				why,
				rimText,
				defenderText,
				ancient ~= nil and ancient:GetHealth() / math.max(1, ancient:GetMaxHealth()) or 0,
				tostring(advantage.why)
			)
		)
	end
	return true
end
-- A lane id (1-3) or the base rim's "base" as text for a log line.
function Push.LaneText(lane)
	return ({ [Lane.Top] = "top", [Lane.Mid] = "mid", [Lane.Bot] = "bot" })[lane] or tostring(lane)
end
-- The running window was kept for defended base creeps in the last second (Push.BaseCreepsDefendedRead), and `lane`
-- (a defend ping's lane) is one of our base lanes then (nil: no lane given, not covered).
function Push.CreepsDefendedNow(advantage, now, lane)
	return advantage ~= nil
		and advantage.desire ~= nil
		and now - (advantage.creepsKeptAt or -999) <= 1
		and lane ~= nil
		and (advantage.creepsDefendedLanes or {})[lane] == true
end
-- [SHy-PUSH] <hero> push-gate-skip why=defend-ping covered=creeps-defended lane= window=: a defend ping did not stop
-- this bot's push in a window kept for defended base creeps. Once per 10s per bot.
function Push.LogDefendPingSkip(bot, lane, advantage)
	local now = DotaTime()
	if now < (bot._defendPingSkipLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._defendPingSkipLogAt = now + 10
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s push-gate-skip why=defend-ping covered=creeps-defended lane=%s window=%s",
			now,
			ShortHeroName(bot),
			tostring(lane),
			tostring(advantage ~= nil and advantage.why or "-")
		)
	)
end
-- Roshan waits for the next enemy base building in reach (PushRules.RoshanWaitsForTarget, #405 game 256 t=5457-5467).
-- Read from mode_roshan_generic.lua before a new call; once a second per team. The building: a standing barracks, T4
-- or Ancient that can be hit now, the one nearest to our second-nearest living hero (ROSHAN_WAIT_HEROES). The clock:
-- the shortest respawn of all their dead (KillWindow.FirstBack; #87 game 316 t=2214: the window's read and
-- KillWindow.DeadCounts leave out a hero within 5s of his respawn, so Magnus 2s from his read as Techies' 26s). The
-- take: that hero's walk and the building's fall at the team's damage (the base-first estimate, as Push.DeadHgTarget
-- reads it). Line (per team, on a change of the answer or the building, else every 5s while it waits): [SHy-PUSH]
-- <hero> wipe-vs-roshan team= winner=push why=target-in-reach target= dist= take= respawnLeft= dead= window= left=;
-- when the wait ends: winner=roshan why=far|short|no-window|no-target. left=: each dead enemy's respawn left
-- (name:seconds, shortest first), dead=: all of them, low=: how many of those clocks are the lower bound of an
-- estimated respawn (PushRules.RespawnLowerBound, #87 game 433 t=3064: Sand King's 65 s estimate, back in 54 s).
-- An enemy of left= who comes back within take= of a winner=push line (Push.RoshanWaitBackCheck) prints, once per
-- enemy: [SHy-PUSH] <hero> wipe-vs-roshan-back team= enemy= target= since= take= deadFor= clock= rate= kind=. rate= is
-- deadFor / clock: a buyback or an Aegis comes back well under the clock (game 335 t=3917: Bloodseeker after 2 s), a
-- clock that ran long reads near 1 (game 433: 54 / 65 = 0.83). kind=long at a rate of ROSHAN_WAIT_BACK_LONG or more
-- (the clock ran long), else kind=early (a buyback or an Aegis). Only read while a Roshan desire reads the wait.
Push.ROSHAN_WAIT_BACK_LONG = 0.7
Push.roshanWait = {}
-- The enemies of the last winner=push line still being watched: state.watch = { at =, untilAt =, target =, take =,
-- names = { [name] = true }, said = { [name] = true } }. Read once a second with the wait.
function Push.RoshanWaitBackCheck(bot, state, now, team)
	local watch = state.watch
	if watch == nil then
		return
	end
	if now > watch.untilAt or now < watch.at then
		state.watch = nil
		return
	end
	for name in pairs(watch.names) do
		if not watch.said[name] then
			local backAgo, deadFor, clock = KillWindow.LastBack(name)
			if backAgo ~= nil and now - backAgo >= watch.at - 1 then
				watch.said[name] = true
				local rate = deadFor ~= nil and clock ~= nil and clock > 0 and deadFor / clock or nil
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s wipe-vs-roshan-back team=%s enemy=%s target=%s since=%.0f take=%.0f deadFor=%s clock=%.0f rate=%s kind=%s",
						now,
						ShortHeroName(bot),
						team == TEAM_DIRE and "dire" or "radiant",
						name,
						watch.target,
						now - backAgo - watch.at,
						watch.take,
						deadFor ~= nil and string.format("%.0f", deadFor) or "-",
						clock or 0,
						rate ~= nil and string.format("%.2f", rate) or "-",
						(rate == nil or rate >= Push.ROSHAN_WAIT_BACK_LONG) and "long" or "early"
					)
				)
			end
		end
	end
end
function Push.RoshanWaitsForBaseTarget(bot)
	local ok, wait = pcall(Push.RoshanWaitsForBaseTargetRaw, bot)
	if not ok then
		if not Push.roshanWaitErrorLogged then
			Push.roshanWaitErrorLogged = true
			pcall(print, string.format("[SHy-ERROR] t=%.0f push roshan-wait: %s", DotaTime(), tostring(wait)))
		end
		return false
	end
	return wait == true
end
function Push.RoshanWaitsForBaseTargetRaw(bot)
	local team = GetTeam()
	local now = DotaTime()
	local state = Push.roshanWait[team]
	if state == nil then
		state = { at = -999, on = false, target = nil, logAt = -999, logKey = nil }
		Push.roshanWait[team] = state
	end
	if now - state.at < 1 and now >= state.at then
		return state.on
	end
	state.at = now
	local adv = advantageByTeam[team]
	local dead, minLeft, leftText, rests, lows = KillWindow.FirstBack()
	-- Its own pcall: an error here must not turn the wait off (the caller's pcall answers false).
	pcall(Push.RoshanWaitBackCheck, bot, state, now, team)
	local group = Push.DeadHgGroup()
	local enemyTeam = GetOpposingTeam()
	local buildings = {}
	local function add(unit)
		if Push.IsBuildingStanding(unit) and not unit:IsInvulnerable() then
			buildings[#buildings + 1] = unit
		end
	end
	add(GetAncient(enemyTeam))
	add(GetTower(enemyTeam, Tower.Base1))
	add(GetTower(enemyTeam, Tower.Base2))
	for barracksId = 0, 5 do
		add(GetBarracks(enemyTeam, barracksId))
	end
	local best, bestDist, bestSpeed = nil, nil, nil
	for _, building in ipairs(buildings) do
		local location = building:GetLocation()
		local list = {}
		for _, member in ipairs(group.members or {}) do
			list[#list + 1] = {
				dist = math.sqrt((member.x - location.x) ^ 2 + (member.y - location.y) ^ 2),
				speed = member.speed,
			}
		end
		local dist, speed = PushRules.ReachDist(list, PushRules.ROSHAN_WAIT_HEROES)
		if dist ~= nil and (bestDist == nil or dist < bestDist) then
			best, bestDist, bestSpeed = building, dist, speed
		end
	end
	local take = nil
	if best ~= nil then
		local baseFirst = Push.baseFirstCache ~= nil and Push.baseFirstCache[team] or nil
		local dmg5s = baseFirst ~= nil
				and now - (baseFirst.at or -999) <= Push.BASE_FIRST_T4_FRESH
				and baseFirst.src ~= "estimate-raw"
				and baseFirst.dmg5s
			or nil
		take = PushRules.ReachTake(bestDist, bestSpeed, PushRules.FallSeconds(best:GetHealth(), dmg5s))
	end
	local on, why = PushRules.RoshanWaitsForTarget({
		dist = bestDist,
		respawnLeft = minLeft,
		take = take,
		was = state.on and state.target == best,
	})
	local wasOn = state.on
	state.on, state.target = on, on and best or nil
	local targetName = best ~= nil and (string.gsub(best:GetUnitName(), "npc_dota_", "")) or "-"
	-- Watch the dead of this winner=push read for the take's seconds (the back line above).
	if on and take ~= nil then
		local watch = state.watch
		if watch == nil or watch.target ~= targetName then
			watch = { at = now, target = targetName, names = {}, said = {} }
			state.watch = watch
		end
		watch.untilAt, watch.take = now + take, take
		for _, entry in ipairs(rests or {}) do
			watch.names[entry.name] = true
		end
	end
	local key = tostring(on) .. "|" .. targetName
	if (on and (key ~= state.logKey or now >= state.logAt)) or (wasOn and not on) then
		state.logKey, state.logAt = key, now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s wipe-vs-roshan team=%s winner=%s why=%s target=%s dist=%s take=%s respawnLeft=%s dead=%d window=%s left=%s low=%d",
				now,
				ShortHeroName(bot),
				team == TEAM_DIRE and "dire" or "radiant",
				on and "push" or "roshan",
				why,
				targetName,
				Push.WipeRoshText(bestDist, "%.0f"),
				Push.WipeRoshText(take, "%.0f"),
				Push.WipeRoshText(minLeft, "%.0f"),
				dead or 0,
				adv ~= nil and adv.desire ~= nil and tostring(adv.why) or "-",
				tostring(leftText or "-"),
				lows or 0
			)
		)
	end
	return on
end
-- The team's advantage window is running (for bots/lib/systems/roshan_window.lua's peek): read within the last 2s.
-- A window whose hold dropped (Push.WindowHoldTick, #405: the push group can't take its target) is not running for
-- its readers: the heal-trip and retreat-TP holds, the farm-TP skip, Roshan's yield, the wave watch's base window and
-- the window walk all let go. Its bookkeeping (lane, target, the hold's re-read) goes on in ReadAdvantage.
function Push.AdvantageActive(team)
	local advantage = advantageByTeam[team or GetTeam()]
	return advantage ~= nil
		and advantage.desire ~= nil
		and not advantage.holdDropped
		and DotaTime() - (advantage.at or -999) <= 2
end
-- The team's last advantage-window end (DotaTime), nil before the first one. For farm's after-safe free (#87 D2,
-- FarmMode.AfterSafeFreeTick): a window end after the safe stop's own one ends it.
function Push.WindowEndAt(team)
	local advantage = advantageByTeam[team or GetTeam()]
	return advantage ~= nil and advantage.windowEndAt or nil
end
-- The running advantage window's why and the seconds until its first dead enemy respawns (for the heal-trip hold in
-- ability_item_usage_generic.lua, PushRules.HealTripHold), else nil. Third and fourth: the enemy heroes dead now, and
-- whether the window's target is a T4 or the Ancient (game 103 t=1927: the why read dead2 with three dead).
function Push.AdvantageWindow(team)
	if not Push.AdvantageActive(team) then
		return nil
	end
	local advantage = advantageByTeam[team or GetTeam()]
	local baseTarget = Push.WindowFort() ~= nil or advantage.lane ~= nil and Push.WindowT4(advantage.lane) ~= nil
	-- Fifth (game 104 fix 3): where the window's group is, its target building or else its lane's front (nil: none).
	local groupLoc = nil
	if Push.IsBuildingStanding(advantage.laneTarget) then
		groupLoc = advantage.laneTarget:GetLocation()
	elseif advantage.lane ~= nil then
		groupLoc = GetLaneFrontLocation(team or GetTeam(), advantage.lane, 0)
	end
	return advantage.why, advantage.minLeft, advantage.dead, baseTarget, groupLoc
end
-- The running advantage window on this lane (#324): true, its seconds until the first respawn (nil: none) and its
-- target building (nil: none standing); false while no window runs on this lane.
function Push.AdvantageWindowOnLane(lane)
	if not Push.AdvantageActive(GetTeam()) then
		return false
	end
	local advantage = advantageByTeam[GetTeam()]
	if advantage.lane == nil or advantage.lane ~= lane then
		return false
	end
	local target = Push.IsBuildingStanding(advantage.laneTarget) and advantage.laneTarget or nil
	return true, advantage.minLeft, target
end
-- Seconds until our Aegis expires, from Roshan's last kill (PushRules.AegisLeft; game 107 fix A.3), or nil (no kill,
-- expired, or our team holds no Aegis).
function Push.AegisLeft()
	if not Fu.DoesTeamHaveAegis() then
		return nil
	end
	return PushRules.AegisLeft(Fu.GetRoshanKillTime(), DotaTime(), Fu.IsModeTurbo())
end
-- Evidence for a wipe / dead3 window that meets a Roshan call or take (#12, game 106 33:55: the wiped-out enemy left a
-- 16% T4, and the team finished a 0.66 Roshan instead). The maintainer, 2026-12-03: "let's collect more evidence. i
-- lean to finish the ancient after wipe and retreat when more enemy hero respawn or bot is unhealthy". Logging only:
-- no decision reads these functions, and both callers run them under pcall (Push.WipeRoshSafe).
-- The enemy's standing buildings: { kind = "tower"|"barracks"|"fort", id =, name =, unit = }.
function Push.WipeRoshBuildings()
	local enemy = GetOpposingTeam()
	local list = {}
	for id = Tower.Top1, Tower.Base2 do
		local unit = GetTower(enemy, id)
		if Push.IsBuildingStanding(unit) then
			list[#list + 1] = { kind = "tower", id = id, name = tostring(Tower[id] or id), unit = unit }
		end
	end
	for id = Barracks.TopMelee, Barracks.BotRanged do
		local unit = GetBarracks(enemy, id)
		if Push.IsBuildingStanding(unit) then
			list[#list + 1] = { kind = "barracks", id = id, name = tostring(Barracks[id] or id), unit = unit }
		end
	end
	local fort = GetAncient(enemy)
	if Push.IsBuildingStanding(fort) then
		list[#list + 1] = { kind = "fort", id = 0, name = "Fort", unit = fort }
	end
	return list
end
-- The last HP ratio we saw on each enemy building, per team: { [name] = { ratio =, at = } }. A building in the fog reads
-- 666 HP and refuses GetMaxHealth, and the group at Roshan rarely sees their base (game 106: the 16% T4 was read by a
-- bot standing next to it, minutes before). Refreshed every 2s from Push.GetPushDesire, outside the window too.
Push.wipeRoshSeen = {}
function Push.WipeRoshSeenTick(now)
	local team = GetTeam()
	local seen = Push.wipeRoshSeen[team]
	if seen == nil then
		seen = { at = -999, hp = {} }
		Push.wipeRoshSeen[team] = seen
	end
	if now - seen.at < 2 and now >= seen.at then
		return seen
	end
	seen.at = now
	for _, building in ipairs(Push.WipeRoshBuildings()) do
		if building.unit:CanBeSeen() then
			seen.hp[building.name] = {
				ratio = building.unit:GetHealth() / math.max(1, building.unit:GetMaxHealth()),
				at = now,
			}
		end
	end
	return seen
end
-- HP ratio of a building: seen now (age 0), else the last ratio seen and its age in seconds, else nil.
function Push.WipeRoshHp(name, unit, now)
	if not Push.IsBuildingStanding(unit) then
		return nil
	end
	if unit:CanBeSeen() then
		return unit:GetHealth() / math.max(1, unit:GetMaxHealth()), 0
	end
	local seen = Push.wipeRoshSeen[GetTeam()]
	local last = seen ~= nil and name ~= nil and seen.hp[name] or nil
	if last == nil then
		return nil
	end
	return last.ratio, now - last.at
end
-- "0.16" seen now, "0.16@14" last seen 14s ago, "-" never seen.
function Push.WipeRoshHpText(ratio, age)
	if ratio == nil then
		return "-"
	end
	if (age or 0) < 1 then
		return string.format("%.2f", ratio)
	end
	return string.format("%.2f@%.0f", ratio, age)
end
-- The Roshan side of the line: his HP ratio (nil unseen), the seconds our heroes within 900 of him need to kill him
-- (right-clicks through his armor at half, as mode_roshan_generic.lua's TakeTimeNeeded, plus RoshanSpells.SpellDps;
-- nil with nobody there) and how many of ours are there.
function Push.WipeRoshRoshan()
	local roshan = Utils.GameStates and Utils.GameStates.roshHandle
	if not isValidUnit(roshan) or not roshan:CanBeSeen() then
		return nil, nil, 0
	end
	local hp = roshan:GetHealth()
	local ratio = hp / math.max(1, roshan:GetMaxHealth())
	local RoshanSpells = require(GetScriptDirectory() .. "/lib/systems/roshan_spells")
	local dps, near = 0, 0
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and GetUnitToUnitDistance(member, roshan) <= 900
		then
			near = near + 1
			local secondsPerAttack = member:GetSecondsPerAttack()
			if secondsPerAttack ~= nil and secondsPerAttack > 0 then
				dps = dps + member:GetAttackDamage() / secondsPerAttack * 0.5
			end
			dps = dps + (RoshanSpells.SpellDps(member) or 0)
		end
	end
	return ratio, near > 0 and hp / math.max(1, dps) or nil, near
end
-- Our living heroes' modes: how many are in the Roshan mode and how many in a push mode.
function Push.WipeRoshModes()
	local inRosh, inPush = 0, 0
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() then
			local ok, mode = pcall(function()
				return member:GetActiveMode()
			end)
			if ok and mode == BotMode.Roshan then
				inRosh = inRosh + 1
			elseif
				ok
				and (mode == BotMode.PushTowerTop or mode == BotMode.PushTowerMid or mode == BotMode.PushTowerBot)
			then
				inPush = inPush + 1
			end
		end
	end
	return inRosh, inPush
end
-- Runs a wipe-vs-roshan function under pcall: an error prints one [SHy-PUSH] wipe-vs-roshan error= line per team and
-- changes nothing else.
function Push.WipeRoshSafe(fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		Push.wipeRoshErrors = Push.wipeRoshErrors or {}
		if not Push.wipeRoshErrors[GetTeam()] then
			Push.wipeRoshErrors[GetTeam()] = true
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s wipe-vs-roshan error=%s",
					DotaTime(),
					GetTeam() == TEAM_DIRE and "dire" or "radiant",
					tostring(err)
				)
			)
		end
	end
end
function Push.WipeRoshText(value, fmt)
	return value ~= nil and string.format(fmt, value) or "-"
end
-- Line (per team, on a change of winner / Roshan state / target, else at most once per 5s; read once a second per
-- bot): [SHy-PUSH] <hero> wipe-vs-roshan team= window= dead= respawnLeft= winner=roshan|push inRosh= inPush=
-- running=take|call|beats rosh= push= roshHp= roshKill= roshers= target= targetHp= walk= exposed= alive= groupHp= lane=.
-- winner: roshan when more of our heroes are in the Roshan mode than in a push mode (rosh= / push= are this bot's
-- desires). HPs read "0.16@14" when last seen 14s ago. Called from Push.GetPushDesire with this lane's push desire
-- before the Roshan yield.
function Push.WipeVsRoshanNote(bot, lane, pushDesire, roshDesire, yielded, now)
	Push.WipeRoshSeenTick(now)
	local advantage = advantageByTeam[GetTeam()]
	if advantage == nil or advantage.desire == nil or now - (advantage.at or -999) > 2 or Fu.IsMeepoClone(bot) then
		return
	end
	local note = advantage.wipeRosh
	local why = advantage.why or ""
	if note == nil and not (string.find(why, "wipe", 1, true) or string.find(why, "dead3", 1, true)) then
		return
	end
	if advantage.lane ~= nil and lane ~= advantage.lane then
		return
	end
	-- Read once a second per bot: each bot's own Roshan desire is part of the read.
	if now < (bot._wipeRoshCheckAt or -999) then
		return
	end
	bot._wipeRoshCheckAt = now + 1
	local inRosh, inPush = Push.WipeRoshModes()
	local running = nil
	if inRosh > 0 then
		running = "take"
	else
		local ok, RoshanWindow = pcall(require, GetScriptDirectory() .. "/lib/systems/roshan_window")
		if ok and RoshanWindow ~= nil and RoshanWindow.State(GetTeam()).armed then
			running = "call"
		elseif
			yielded
			or (roshDesire ~= nil and now - (bot._roshDesireAt or -999) < 1 and roshDesire > (pushDesire or 0))
		then
			running = "beats"
		end
	end
	if running == nil then
		return
	end
	local winner = inRosh > inPush and "roshan" or "push"
	-- The window's target as WindowLane set it (read only: Push.WindowFort can set it, and this line changes nothing).
	local target = advantage.laneTarget
	if not Push.IsBuildingStanding(target) then
		target = nil
	end
	local targetName = target ~= nil and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-"
	local key = winner .. "|" .. running .. "|" .. targetName
	if note ~= nil and key == note.key and now - note.lastAt < 5 then
		return
	end
	local buildings = Push.WipeRoshBuildings()
	if note == nil then
		-- What stands when the first line prints; Push.WipeVsRoshanEnd names what fell since.
		note = { startAt = now, killAt = Fu.GetRoshanKillTime(), standing = {}, lines = 0 }
		for _, building in ipairs(buildings) do
			note.standing[#note.standing + 1] = { kind = building.kind, id = building.id, name = building.name }
		end
		advantage.wipeRosh = note
	end
	note.key, note.lastAt, note.lines = key, now, note.lines + 1
	local roshHp, roshKill, roshers = Push.WipeRoshRoshan()
	-- The target's last-seen key, and the lowest T4, barracks or Ancient that can be hit now (seen or last seen).
	local targetKey = nil
	local exposedName, exposedHp, exposedAge = "-", nil, nil
	for _, building in ipairs(buildings) do
		if building.unit == target then
			targetKey = building.name
		end
		local tier = building.kind == "tower" and PushRules.TowerTier(building.unit:GetUnitName()) or nil
		if (building.kind ~= "tower" or tier == 4) and not building.unit:IsInvulnerable() then
			local hp, age = Push.WipeRoshHp(building.name, building.unit, now)
			if hp ~= nil and (exposedHp == nil or hp < exposedHp) then
				exposedName, exposedHp, exposedAge = building.name, hp, age
			end
		end
	end
	-- Our living heroes: count, average HP, and the slowest one's walk to the target.
	local alive, hpSum, walk = 0, 0, nil
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() then
			alive = alive + 1
			hpSum = hpSum + Fu.GetHP(member)
			if target ~= nil then
				local seconds = GetUnitToUnitDistance(member, target)
					/ math.max(100, member:GetCurrentMovementSpeed() or 300)
				walk = math.max(walk or 0, seconds)
			end
		end
	end
	local enemiesAlive = 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			enemiesAlive = enemiesAlive + 1
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s wipe-vs-roshan team=%s window=%s dead=%d respawnLeft=%s winner=%s inRosh=%d inPush=%d running=%s rosh=%s push=%.2f roshHp=%s roshKill=%s roshers=%d target=%s targetHp=%s walk=%s exposed=%s:%s alive=%d/%d groupHp=%.2f lane=%s",
			now,
			ShortHeroName(bot),
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			why,
			advantage.dead or 0,
			Push.WipeRoshText(advantage.minLeft, "%.0f"),
			winner,
			inRosh,
			inPush,
			running,
			Push.WipeRoshText(roshDesire, "%.2f"),
			pushDesire or 0,
			Push.WipeRoshText(roshHp, "%.2f"),
			Push.WipeRoshText(roshKill, "%.0f"),
			roshers,
			targetName,
			Push.WipeRoshHpText(Push.WipeRoshHp(targetKey, target, now)),
			Push.WipeRoshText(walk, "%.0f"),
			exposedName,
			Push.WipeRoshHpText(exposedHp, exposedAge),
			alive,
			enemiesAlive,
			alive > 0 and hpSum / alive or 0,
			tostring(lane)
		)
	)
end
-- The window that printed wipe-vs-roshan lines ended (ReadAdvantage). Line: [SHy-PUSH] <team> wipe-vs-roshan-end why=
-- (the advantage-end why) dur= lines= fell=<enemy buildings standing at the first line and gone now, or -> roshDied=
-- roshHp= (Roshan's HP now, "-" unseen or dead).
function Push.WipeVsRoshanEnd(advantage, endWhy, now)
	local note = advantage.wipeRosh
	advantage.wipeRosh = nil
	if note == nil then
		return
	end
	local enemy = GetOpposingTeam()
	local fell = {}
	for _, building in ipairs(note.standing) do
		local unit
		if building.kind == "tower" then
			unit = GetTower(enemy, building.id)
		elseif building.kind == "barracks" then
			unit = GetBarracks(enemy, building.id)
		else
			unit = GetAncient(enemy)
		end
		if not Push.IsBuildingStanding(unit) then
			fell[#fell + 1] = building.name
		end
	end
	local killAt = Fu.GetRoshanKillTime()
	local roshHp = Push.WipeRoshRoshan()
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s wipe-vs-roshan-end why=%s dur=%.0f lines=%d fell=%s roshDied=%s roshHp=%s",
			now,
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			tostring(endWhy),
			now - note.startAt,
			note.lines,
			#fell > 0 and table.concat(fell, ",") or "-",
			tostring(killAt > 0 and killAt ~= note.killAt),
			Push.WipeRoshText(roshHp, "%.2f")
		)
	)
end
-- [SHy-PUSH] aegis-stay why=own-hp|retreat-tp (#12, game 103): the Aegis holder stayed in the advantage window where the
-- own-HP cap or a retreat TP would have sent it home. Once per 10s per bot and why.
function Push.LogAegisStay(bot, why)
	bot._aegisStayPushLogAt = bot._aegisStayPushLogAt or {}
	if DotaTime() < (bot._aegisStayPushLogAt[why] or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._aegisStayPushLogAt[why] = DotaTime() + 10
	local adv = advantageByTeam[GetTeam()] or {}
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s aegis-stay why=%s hp=%.2f window=%s",
			DotaTime(),
			ShortHeroName(bot),
			why,
			Fu.GetHP(bot),
			tostring(adv.why)
		)
	)
end
-- A bot whose heal trip was held in a wipe window (bot._healTripHeldUntil, set by the TP rule) keeps its push down to
-- PushRules.HEAL_TRIP_HELD_HP instead of the wipe floor (PushRules.OwnHpCap), so it stays at the push. Returns the HP
-- under which its push is capped, or nil when the hold does not apply.
-- In any advantage window (game 104 fix 3: a trip held in a dead3 or base window too) the floor is
-- PushRules.HEAL_TRIP_HELD_HP_ALIVE (PushRules.HealTripHeldHp), so the push walks it back to the window's group.
-- A bot whose low-HP retreat TP is held (bot._retreatTpHeldUntil, Usage.RetreatTpHeld in ability_item_usage_generic.lua,
-- game 105 fix A.4): PushRules.RETREAT_TP_HOLD_HP, so the push mode holds it out of the towers' reach
-- (Push.RetreatTpHeldThink) instead of the retreat walking it home.
function Push.HealTripHeldFloor(bot, wipeWindow, window)
	if (wipeWindow or window) and DotaTime() < (bot._retreatTpHeldUntil or -999) then
		return PushRules.RETREAT_TP_HOLD_HP
	end
	if (wipeWindow or window) and DotaTime() < (bot._healTripHeldUntil or -999) then
		return PushRules.HealTripHeldHp(wipeWindow)
	end
	return nil
end
-- The lane of a human's push order (#222) a bot of this team carries out: noted by Push.GetPushDesire, read by
-- WindowLane within 2s.
local function NoteOrderLane(lane)
	local team = GetTeam()
	advantageByTeam[team] = advantageByTeam[team] or { at = -999, desire = nil, why = "none" }
	advantageByTeam[team].orderLane = lane
	advantageByTeam[team].orderAt = DotaTime()
end
-- The strength push's lane and target for this advantage window (StrengthPush.LaneHint; #12, game 101 t=1680: the Aegis
-- window picked lane 1 while the strength push had gone back to lane 2 / badguys_tower4 a second earlier). Required
-- here, not at the top: strength_push is loaded by the push mode files. Returns lane, target, why, or nil.
function Push.StrengthLaneHint(adv)
	-- The team's fresh lane switch first (Push.LaneSwitchFollow, PR #327 item 23): window-lane why=switch. Its target is
	-- a T3, so Push.WindowT4's read finds no T4 meanwhile, as from the strength push that follows the same switch.
	local switchLane, switchT3 = Push.LaneSwitchFollow(adv.lane, "window")
	if switchLane ~= nil then
		return switchLane, switchT3, "switch"
	end
	local ok, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	if not ok or type(StrengthPush) ~= "table" or StrengthPush.LaneHint == nil then
		return nil
	end
	return StrengthPush.LaneHint(GetTeam(), string.find(tostring(adv.why or ""), "aegis", 1, true) ~= nil)
end
-- The strength push's high-ground go on this lane (StrengthPush.NoteHgGo, game 104 fix 6); required here for the same
-- reason as above.
function Push.NoteStrengthHgGo(lane)
	local ok, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	if ok and type(StrengthPush) == "table" and StrengthPush.NoteHgGo ~= nil then
		StrengthPush.NoteHgGo(GetTeam(), lane, DotaTime())
	end
end
-- The lane of this team's running strength push (StrengthPush.State), or nil; required here for the same reason as above.
function Push.StrengthPushLane(team)
	local ok, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	if not ok or type(StrengthPush) ~= "table" or StrengthPush.State == nil then
		return nil
	end
	local state = StrengthPush.State(team)
	return state.active and state.lane or nil
end
-- Is this bot in the running strength push of this lane (StrengthPush.LaneDesire stamps bot._strengthJoin every think it
-- joins)? The high-ground gate then lets it gather below and go up with the others, as in an advantage window (game 251
-- 53:24: Life Stealer and Silencer stood at Radiant's mid T4 with 4-5 enemies alive, `hgMode=cap allies=2`; the
-- strength push's floor lifted the cap's 0.15 to 0.78 and the two went up alone).
function Push.InStrengthPush(bot, lane)
	local join = bot._strengthJoin
	return join ~= nil and join.lane == lane and DotaTime() - (join.at or -999) <= 1
end
-- An advantage window ended (StrengthPush.NoteWindowEnd, game 213 fix); required here for the same reason as above.
function Push.NoteStrengthWindowEnd(now, why)
	local ok, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	if ok and type(StrengthPush) == "table" and StrengthPush.NoteWindowEnd ~= nil then
		StrengthPush.NoteWindowEnd(GetTeam(), now, why)
	end
end
-- The strength push's close-out (StrengthPush.CloseOutGo, #405 / #87): go and why while a strength window runs in a won
-- game; required here for the same reason as above. Returns false without it.
function Push.StrengthCloseOut()
	local ok, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	if not ok or type(StrengthPush) ~= "table" or StrengthPush.CloseOutGo == nil then
		return false, nil
	end
	local okRead, go, why = pcall(StrengthPush.CloseOutGo, GetTeam())
	if not okRead then
		return false, nil
	end
	return go == true, why
end
-- The lane-front gate's exemption (FinishTower, PushRules.FinishLaneFrontRefuses; #87 item 149, game 242 t=791-796:
-- `finish-tower-check why=lane-front front=2728-2908` on Radiant's mid T1 at 393 HP, ratio 0.22, from bots 1083-1154
-- away, the same second as `finish-tower why=low-in-reach`). For a tower FINISH_LANE_FRONT_RANGE or more from this
-- lane's front: lowInReach (PushRules.LowInReach, and our 5s damage at it beats its HP, as Push.FinishExemptArm's)
-- and sameLane (this lane is the tower's, Push.LowInReachLane). Line (per bot and lane, 15s): [SHy-PUSH]
-- finish-lane-front-exempt hp= ratio= dist= front= lane=.
function Push.FinishFrontLowInReach(bot, tower, lane, frontDist)
	if (frontDist or 0) < PushRules.FINISH_LANE_FRONT_RANGE then
		return false, false
	end
	local towerRatio = tower:GetHealth() / math.max(1, tower:GetMaxHealth())
	local botDist = GetUnitToUnitDistance(bot, tower)
	if towerRatio >= PushRules.LOW_IN_REACH_HP or botDist > PushRules.LOW_IN_REACH_RANGE then
		return false, false
	end
	local frontAllies, frontDamage5s = Push.TowerHitters(tower)
	local lowInReach = PushRules.LowInReach({
		attackable = Fu.CanBeAttacked(tower) and not Push.HasBackdoorProtect(tower),
		hpRatio = towerRatio,
		distance = botDist,
		enemiesNear = #(Fu.GetEnemiesNearLoc(tower:GetLocation(), 1200) or {}),
		alliesNear = frontAllies,
	}) and (frontDamage5s or 0) >= tower:GetHealth()
	local sameLane = lowInReach and Push.LowInReachLane(bot, tower) == lane
	if sameLane and DotaTime() >= ((bot._finishFrontExemptAt or {})[lane] or -999) then
		bot._finishFrontExemptAt = bot._finishFrontExemptAt or {}
		bot._finishFrontExemptAt[lane] = DotaTime() + 15
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s finish-lane-front-exempt hp=%d ratio=%.2f dist=%d front=%d lane=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tower:GetHealth(),
				towerRatio,
				math.floor(botDist),
				math.floor(frontDist),
				tostring(lane)
			)
		)
	end
	return lowInReach == true, sameLane == true
end
-- The advantage window's lane (#12, game 087 27:32-28:26: the Aegis window went lane 3, then 1 at 1669, then mid from
-- 1684, about 30 of its 54s spent walking; the human had pinged mid at 1658-1660). teamPushLane is worked out again
-- every 0.1s (Push.WhichLaneToPush, from where the bots stand), so it hopped as they walked. Now the first pick in a
-- window is kept until the window ends, a human's push order takes its lane at once, and the lane is picked again
-- only when the building it was locked on falls. Line (per team, on a change, Push.LogWindowLane): window-lane lane=
-- why=pick|ping|target-down|restart-kept|restart-repick|strength|aegis-strength|t4-window|hg-gate|long-window was=
-- window= (strength / aegis-strength: Push.StrengthLaneHint, game 101; restart-*: PushRules.WindowRestart, #324).
-- The window's lane target becomes a T4 while base-first fits (#335, game 102 t=1735: `base-first
-- target=badguys_tower4 need=16 window=42`, but the window's target stayed `badguys_range_rax_mid` and the bots walked
-- to the mid barracks for 15s). Push.BaseFirstT4 comes from #335's base-first check (nil without it: nothing happens).
-- Set once: a target that is already a T4 or the Ancient is kept until it falls (WindowLane then picks again, and this
-- runs again). Push.WindowT4 and pickPushTarget's T4 filter then apply on the window lane. Line (per team, on a change):
-- [SHy-PUSH] window-target why=base-first lane= was= target= from=.
function Push.WindowBaseFirstT4(bot, adv)
	if Push.BaseFirstT4 == nil or adv == nil or adv.lane == nil then
		return
	end
	local current = adv.laneTarget
	if Push.IsBuildingStanding(current) then
		local name = current:GetUnitName()
		if PushRules.IsT4Name(name) or PushRules.IsFortName(name) then
			return
		end
	end
	-- No T4 while a T4 window's end is held (Push.T4EndHeld, live game 56070de fix).
	if Push.T4EndHeld(adv) then
		return
	end
	local t4 = Push.BaseFirstT4(bot)
	-- Not a T4 the dead window's high-ground gate refuses (game 122 fix; Push.DeadHgWindowCheck would swap it back), nor
	-- one #615's T4 rule refuses in any window (game 314 t=2983: the wipe window took goodguys_tower4 here with no t4-take
	-- line; the dead-window gate asks the rule only in a dead2 / dead3 window). Push.BaseFirstT4Refused logs t4-skip /
	-- t4-take src=base-first (a skip here sends no window-lane why=hg-gate: the window keeps its own target).
	if t4 == nil or Push.DeadHgRefuses(adv, t4) or Push.BaseFirstT4Refused(t4, bot) then
		return
	end
	adv.laneTarget, adv.baseFirstTarget = t4, t4
	if not Fu.IsMeepoClone(bot) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-target why=base-first lane=%s was=%s target=%s from=%s",
				DotaTime(),
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				tostring(adv.lane),
				current ~= nil and not current:IsNull() and (string.gsub(current:GetUnitName(), "npc_dota_", "")) or "-",
				(string.gsub(t4:GetUnitName(), "npc_dota_", "")),
				ShortHeroName(bot)
			)
		)
	end
end
-- The enemy T3s (#12, live game 56070de fix, PushRules.T4WindowRoute): per lane 1..3 { t3Down =, spot = { x =, y = } }
-- (the spot is remembered while the T3 stands, else PushRules.T3_FALLBACK_SPOTS), and the standing ones as
-- { x =, y =, reach =, name =, lane = }. Once per frame per team.
Push.enemyT3Spots = {}
Push.enemyT3InfoCache = {}
function Push.EnemyT3Info()
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.enemyT3InfoCache[team]
	if cache ~= nil and cache.at == now then
		return cache.lanes, cache.live
	end
	local spots = Push.enemyT3Spots[team] or {}
	Push.enemyT3Spots[team] = spots
	local enemy = GetOpposingTeam()
	local fallback = PushRules.T3_FALLBACK_SPOTS[enemy] or {}
	local lanes, live = {}, {}
	for lane, towerId in ipairs({ Tower.Top3, Tower.Mid3, Tower.Bot3 }) do
		local t3 = GetTower(enemy, towerId)
		local standing = Push.IsBuildingStanding(t3)
		if standing then
			local location = t3:GetLocation()
			spots[lane] = { x = location.x, y = location.y }
			local reach = PushRules.T3_REACH
			if t3:CanBeSeen() then
				local ok, range = pcall(function()
					return t3:GetAttackRange()
				end)
				if ok and type(range) == "number" and range > 0 then
					reach = range
				end
			end
			live[#live + 1] = {
				x = location.x,
				y = location.y,
				reach = reach,
				lane = lane,
				name = (string.gsub(t3:GetUnitName(), "npc_dota_", "")),
			}
		end
		lanes[lane] = { t3Down = not standing, spot = spots[lane] or fallback[lane] }
	end
	Push.enemyT3InfoCache[team] = { at = now, lanes = lanes, live = live }
	return lanes, live
end
-- The T4 window's end is held (PushRules.T4_END_HOLD): no T4 is the window's target meanwhile.
function Push.T4EndHeld(adv)
	return adv ~= nil and adv.t4End ~= nil and DotaTime() - adv.t4End.at < PushRules.T4_END_HOLD
end
-- The window's T4 route (PushRules.T4WindowRoute) for `t4`, the lanes' distances read from `bot`. Returns lane, why,
-- lanes, live.
function Push.T4Route(bot, adv, t4)
	local lanes, live = Push.EnemyT3Info()
	for _, info in pairs(lanes) do
		info.dist = info.spot ~= nil and GetUnitToLocationDistance(bot, Vector(info.spot.x, info.spot.y, 0)) or nil
	end
	local location = t4:GetLocation()
	local lane, why = PushRules.T4WindowRoute({
		lane = adv.lane,
		lanes = lanes,
		t4 = { x = location.x, y = location.y },
		liveT3s = live,
	})
	return lane, why, lanes, live
end
local function LogT4Window(bot, adv, what, why, was, lane, target, spot)
	if Fu.IsMeepoClone(bot) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s %s why=%s lane=%s was=%s target=%s to=%s from=%s",
			DotaTime(),
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			what,
			why,
			tostring(lane),
			tostring(was or "-"),
			target ~= nil and not target:IsNull() and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-",
			spot ~= nil and string.format("%d,%d", spot.x, spot.y) or "-",
			ShortHeroName(bot)
		)
	)
end
-- End the T4 window for every pusher at once (PushRules.T4WindowEnd): the window's lane becomes the route lane (a lane
-- whose T3 is down) and its target that lane's next building; for PushRules.T4_END_HOLD seconds no T4 is the target,
-- and pushers deeper than that lane's T3 spot pull out to it (Push.T4PullOutThink). why=barracks (the route lane's
-- barracks first) holds the T4 off the same way, with no pull-out. Line (per team, on the end):
-- [SHy-PUSH] t4-window-end why=short|no-window|unmeasured|live-t3|barracks lane= was= target= to=.
function Push.EndT4Window(bot, adv, why, routeLane, lanes)
	local was = adv.lane
	local lane = routeLane or adv.lane
	-- A pull-out spot only on a lane whose T3 is down (never a live T3's spot).
	local spot = lanes ~= nil and lanes[lane] ~= nil and lanes[lane].t3Down and lanes[lane].spot or nil
	adv.lane = lane
	adv.laneTarget, adv.baseFirstTarget = getLaneTargetBuilding(lane), nil
	adv.t4End = { at = DotaTime(), why = why, lane = lane, spot = spot }
	LogT4Window(bot, adv, "t4-window-end", why, was, lane, adv.laneTarget, spot)
end
-- While the advantage window's target is a T4 (#12, live game 56070de fix): it runs on a lane whose T3 is down, its
-- approach clear of every live T3 (PushRules.T4WindowRoute), and it ends at once for every pusher when base-first's
-- fresh check says it does not fit (PushRules.T4WindowEnd; base-first is #335's Push.BaseFirstFit cache, nil without
-- it). Lines: [SHy-PUSH] t4-window-route why=ok|broken-lane lane= was= (on a lane change), t4-window-end.
function Push.T4WindowGuard(bot, adv)
	local target = adv.laneTarget
	if adv.lane == nil or not Push.IsBuildingStanding(target) or not PushRules.IsT4Name(target:GetUnitName()) then
		return
	end
	if Push.T4EndHeld(adv) then
		return
	end
	local routeLane, routeWhy, lanes = Push.T4Route(bot, adv, target)
	local baseFirst = nil
	local cache = Push.baseFirstCache ~= nil and Push.baseFirstCache[GetTeam()] or nil
	if
		cache ~= nil
		and adv.baseFirstTarget == target
		and DotaTime() - (cache.at or -999) <= PushRules.T4_BASE_FIRST_FRESH
	then
		baseFirst = cache
	end
	local endWhy = PushRules.T4WindowEnd(baseFirst, routeWhy)
	if endWhy ~= nil then
		Push.EndT4Window(bot, adv, endWhy, routeLane, lanes)
		return
	end
	if routeWhy == "barracks" then
		Push.EndT4Window(bot, adv, "barracks", routeLane, lanes)
		return
	end
	if routeLane ~= adv.lane then
		local was = adv.lane
		adv.lane = routeLane
		LogT4Window(bot, adv, "t4-window-route", routeWhy, was, routeLane, target, lanes[routeLane].spot)
	end
end
-- In a T4 window, or after its end (#12, live game 56070de fix): a pusher pulls out to the route lane's T3 spot after
-- an end (PushRules.T4PullOut), and steps out of a live T3's reach + PushRules.T4_ROUTE_MARGIN during the window (no
-- push step under a T3 the window walks past). True when it gave the move. Lines (once per end per bot / every 3s):
-- [SHy-PUSH] t4-window-pull why= lane= to= dist=, t4-window-step-out why=live-t3 tower= dist=.
function Push.T4PullOutThink(bot, lane)
	local adv = advantageByTeam[GetTeam()]
	if adv == nil or adv.desire == nil then
		return false
	end
	local now = DotaTime()
	local enemy = GetOpposingTeam()
	local ended = adv.t4End
	if ended ~= nil and ended.why ~= "barracks" and ended.spot ~= nil then
		local spot = Vector(ended.spot.x, ended.spot.y, 0)
		local toT4, spotToT4 = math.huge, 0
		for _, towerId in ipairs({ Tower.Base1, Tower.Base2 }) do
			local t4 = GetTower(enemy, towerId)
			if Push.IsBuildingStanding(t4) then
				local distance = GetUnitToUnitDistance(bot, t4)
				if distance < toT4 then
					toT4, spotToT4 = distance, GetUnitToLocationDistance(t4, spot)
				end
			end
		end
		local toSpot = GetUnitToLocationDistance(bot, spot)
		if PushRules.T4PullOut({ age = now - ended.at, toSpot = toSpot, toT4 = toT4, spotToT4 = spotToT4 }) then
			if bot._t4PullLoggedFor ~= ended.at and not Fu.IsMeepoClone(bot) then
				bot._t4PullLoggedFor = ended.at
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s t4-window-pull why=%s lane=%s to=%d,%d dist=%d toT4=%d hp=%.2f",
						now,
						ShortHeroName(bot),
						ended.why,
						tostring(ended.lane),
						ended.spot.x,
						ended.spot.y,
						math.floor(toSpot),
						math.floor(toT4),
						Fu.GetHP(bot)
					)
				)
			end
			bot:Action_MoveToLocation(spot)
			return true
		end
	end
	if Push.WindowT4(lane) == nil then
		return false
	end
	local lanes, live = Push.EnemyT3Info()
	local botLocation = bot:GetLocation()
	local tower = PushRules.InTowerReach(botLocation.x, botLocation.y, live, PushRules.T4_ROUTE_MARGIN)
	local spot = lanes[lane] ~= nil and lanes[lane].t3Down and lanes[lane].spot or nil
	if tower == nil or spot == nil then
		return false
	end
	if now >= (bot._t4StepOutLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._t4StepOutLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s t4-window-step-out why=live-t3 lane=%s tower=%s dist=%d to=%d,%d hp=%.2f",
				now,
				ShortHeroName(bot),
				tostring(lane),
				tower.name or "-",
				math.floor(math.sqrt((tower.x - botLocation.x) ^ 2 + (tower.y - botLocation.y) ^ 2)),
				spot.x,
				spot.y,
				Fu.GetHP(bot)
			)
		)
	end
	bot:Action_MoveToLocation(Vector(spot.x, spot.y, botLocation.z))
	return true
end
-- The T4 window's approach (live game 56070de fix): `attackRange` from the T4 toward this lane's T3 spot (the lane the
-- route took), not toward our fountain (which from the Dire T4s is up the mid lane, past the mid T3). nil when there is
-- no spot.
function Push.T4ApproachLocation(lane, t4, attackRange)
	local lanes = Push.EnemyT3Info()
	local spot = lanes[lane] ~= nil and lanes[lane].spot or nil
	if spot == nil then
		return nil
	end
	local location = t4:GetLocation()
	local x, y = PushRules.PointToward(location.x, location.y, spot.x, spot.y, attackRange)
	return Vector(x, y, location.z)
end
local function WindowLane(bot, lane, adv)
	local now = DotaTime()
	local orderLane = adv.orderLane ~= nil and now - (adv.orderAt or -999) <= 2 and adv.orderLane or nil
	local was = adv.lane
	local why = nil
	local hintTarget = nil
	-- A window that starts again after an end (PushRules.WindowRestart; #324 game 100 t=3112-3115, live game 7132d75
	-- t=3863-3865): it keeps the old lane while the old target stands and our heroes are at it (or the end was a few
	-- seconds ago), else it picks again. The kept target is judged by the heroes there (PushRules.HereGoes).
	local restart = nil
	local lastLane = adv.lastLane
	if was == nil and lastLane ~= nil then
		local lastTarget = adv.lastLaneTarget
		local standing = Push.IsBuildingStanding(lastTarget)
		local here = 0
		if standing then
			local location = lastTarget:GetLocation()
			here = PushRules.HereGroup(Push.DeadHgGroup().members, location.x, location.y).n
		end
		restart = PushRules.WindowRestart({
			lastLane = lastLane,
			ago = now - (adv.endedAt or -999),
			standing = standing,
			here = here,
		})
		if restart ~= nil then
			adv.lastLane = nil
		end
	end
	-- A fresh team switch to another (neighbouring) lane wins over the kept lane: the pick below takes it
	-- (Push.StrengthLaneHint, why=switch; headless game 291 t=2553: `window-lane lane=1 why=restart-kept` 7 s after the
	-- switch to lane 2). No restart target then (adv.restartTarget).
	if restart == "restart-kept" and Push.LaneSwitchFollow(lastLane, "window") ~= nil then
		restart = nil
	end
	if orderLane ~= nil and orderLane ~= was then
		adv.lane, why = orderLane, "ping"
		-- A human's push order is not gated (Push.DeadHgWindowCheck).
		adv.deadHgPass = true
	elseif restart == "restart-kept" then
		adv.lane, why = lastLane, restart
	elseif was == nil or adv.laneTarget ~= nil and (adv.laneTarget:IsNull() or not adv.laneTarget:IsAlive()) then
		-- The strength push's lane and target first (Push.StrengthLaneHint: a running strength window, or for an Aegis
		-- window the one that ended for the Aegis), else from where the bots stand.
		-- A restart that does not keep its lane says so (why=restart-repick).
		local repickWhy = restart == "restart-repick" and restart or nil
		local hintLane, hintWhy
		hintLane, hintTarget, hintWhy = Push.StrengthLaneHint(adv)
		if hintLane ~= nil then
			adv.lane, why = hintLane, repickWhy or hintWhy
		else
			adv.lane, why = Push.WhichLaneToPush(bot, lane), repickWhy or (was == nil and "pick" or "target-down")
			-- A target the team reaches before the window ends (Push.WindowReachPick, game 132 fix).
			adv.lane = Push.WindowReachPick(adv, adv.lane, bot)
		end
		-- The lane the team opened stays while a barracks of it stands (#324, game 099 t=2211: the top ranged
		-- barracks fell, the window went mid by where the bots stood, and the heroes back from the fountain went mid
		-- while the top melee barracks stood). WindowStay.OpenedLane keeps `was` while it is open.
		if was ~= nil and require(GetScriptDirectory() .. "/lib/systems/window_stay").OpenedLane(was) == was then
			adv.lane, why = was, "opened"
		end
	end
	if why ~= nil then
		local prevTarget = adv.laneTarget
		adv.laneTarget, adv.baseFirstTarget = hintTarget or getLaneTargetBuilding(adv.lane), nil
		-- An "opened" keep prints once per new target (the lane does not change).
		local keptNew = why == "opened" and adv.laneTarget ~= prevTarget
		if (adv.lane ~= was or keptNew) and not Fu.IsMeepoClone(bot) then
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s window-lane lane=%s why=%s was=%s window=%s target=%s from=%s",
					now,
					GetTeam() == TEAM_DIRE and "dire" or "radiant",
					tostring(adv.lane),
					why,
					tostring(was or "-"),
					tostring(adv.why),
					adv.laneTarget ~= nil and (string.gsub(adv.laneTarget:GetUnitName(), "npc_dota_", "")) or "-",
					ShortHeroName(bot)
				)
			)
		end
		-- No enemy T4 standing: the Ancient at once, with its line (Push.WindowPickNoT4, game 105 fix A.7).
		Push.WindowPickNoT4(adv, prevTarget)
	end
	-- The kept lane's target is judged by the heroes at it (Push.DeadHgTarget's restartKept).
	if why ~= nil then
		adv.restartTarget = restart == "restart-kept" and adv.laneTarget or nil
	end
	local beforeT4 = adv.lane
	Push.WindowBaseFirstT4(bot, adv)
	Push.T4WindowGuard(bot, adv)
	-- The T4 window's own lines (t4-window-end / t4-window-route) name its why; window-lane says the lane moved.
	Push.LogWindowLane(adv, beforeT4, "t4-window", bot)
	Push.DeadHgWindowCheck(adv, bot)
	return adv.lane
end
-- The walk between two points for a push on `lane` (live game 190, PushRules.LanePathCost): to the lane, along it
-- (the lane's length between their amounts), and off it again. Falls back to the straight line when the lane read
-- fails. The lane's length from its start is read once per lane (map geometry, LANE_STEPS points).
Push.LANE_STEPS = 50
Push.laneLength = {}
function Push.LaneLengthAt(lane, amount)
	local cum = Push.laneLength[lane]
	if cum == nil then
		cum = { [0] = 0 }
		local prev = GetLocationAlongLane(lane, 0)
		for i = 1, Push.LANE_STEPS do
			local point = GetLocationAlongLane(lane, i / Push.LANE_STEPS)
			cum[i] = cum[i - 1] + Fu.GetLocationToLocationDistance(prev, point)
			prev = point
		end
		Push.laneLength[lane] = cum
	end
	local x = math.max(0, math.min(1, amount)) * Push.LANE_STEPS
	local i = math.min(Push.LANE_STEPS - 1, math.floor(x))
	return cum[i] + (cum[i + 1] - cum[i]) * (x - i)
end
function Push.LanePathDist(lane, from, to)
	local okA, a = pcall(GetAmountAlongLane, lane, from)
	local okB, b = pcall(GetAmountAlongLane, lane, to)
	if not okA or not okB or a == nil or b == nil or a.amount == nil or b.amount == nil then
		return Fu.GetLocationToLocationDistance(from, to)
	end
	local along = math.abs(Push.LaneLengthAt(lane, b.amount) - Push.LaneLengthAt(lane, a.amount))
	return PushRules.LanePathCost(a.distance, along, b.distance)
end
-- The window TP's landing for a building on `lane` (live game 190, 58:50: from our base to the south outpost for the
-- mid ranged barracks, then a walk back to the mid lane). Fu.GetNearbyLocationToTp scored our spots by the straight
-- line; here each spot (575 toward the target from every live tower of ours, our outposts that are safe as there, the
-- fountain) is scored by Push.LanePathDist, and an outpost needs to beat the best lane spot by a margin
-- (PushRules.WindowTpLandingPick). Returns the landing, its lane path to the target and a name for the log; nil when
-- the target is by our fountain.
function Push.WindowTpSpot(location, lane)
	local team = GetTeam()
	local fountain = Fu.GetTeamFountain()
	if Fu.GetLocationToLocationDistance(location, fountain) <= 2500 then
		return nil
	end
	local cands = {}
	local function add(kind, landing, name)
		cands[#cands + 1] =
			{ kind = kind, landing = landing, name = name, cost = Push.LanePathDist(lane, landing, location) }
	end
	for towerId = 0, 10 do
		local tower = GetTower(team, towerId)
		if tower ~= nil and tower:IsAlive() then
			add(
				"tower",
				Fu.GetLocationTowardDistanceLocation(tower, location, 575),
				(string.gsub(tower:GetUnitName(), "npc_dota_", ""))
			)
		end
	end
	for _, watchTower in pairs(Fu.Site.GetAllWatchTower() or {}) do
		if
			watchTower ~= nil
			and watchTower:GetTeam() == team
			and (
				not Fu.IsEnemyHeroAroundLocation(watchTower:GetLocation(), 600)
				or Fu.IsAllyHeroAroundLocation(watchTower:GetLocation(), 600)
			)
		then
			add("outpost", Fu.GetLocationTowardDistanceLocation(watchTower, location, 575), "outpost")
		end
	end
	add("fountain", fountain, "fountain")
	local index = PushRules.WindowTpLandingPick(cands)
	local pick = index ~= nil and cands[index] or nil
	if pick == nil then
		return nil
	end
	return pick.landing, pick.cost, pick.name
end
-- The high-ground gate before the reach check (#12 game 245 t=2021, 2347: `window-reach pick=1 why=fits` on Radiant's
-- top T3, then `window-lane lane=3 why=hg-gate` moved the window to the bot T2, which nothing had checked by the clock).
-- The gate's own rule on every lane (Push.DeadHgLanes): a refused pick moves to the nearest lane that goes, as
-- Push.DeadHgWindowCheck does later. Returns the pick and { [lane] = true } for the refused lanes. Not a dead2 / dead3
-- window, or its pass is kept: the pick as it is. No lane goes: the pick as it is, and DeadHgWindowCheck ends the window.
-- Line: advantage-skip (Push.LogDeadHgSkip).
function Push.WindowReachGate(adv, pick, group)
	local refused = {}
	if adv.deadHgPass or not PushRules.IsDeadWindow(adv.why) then
		return pick, refused
	end
	local lanes = Push.DeadHgLanes(group, adv.why, adv.deadHgLeft, nil, adv)
	for lane, info in pairs(lanes) do
		if not info.go then
			refused[lane] = true
		end
	end
	local to = refused[pick] and PushRules.DeadWindowLane(lanes) or nil
	if to == nil then
		return pick, refused
	end
	local info = lanes[pick]
	Push.LogDeadHgSkip(info.why, info.target, lanes[to].target, to, adv.why, adv.deadHgLeft, info.eta, group)
	return to, refused
end
-- The window hold's own answer for each lane's building, before the window takes one (#87 item 211: the hold field of
-- PushRules.WindowReachLane). Game 246: the pick took the walk plus 10 s within the whole window, the hold the tower's
-- real fall time within half of it, and the window was dropped in the second it was picked. The hold is PR #550's
-- (#405, Push.WindowHoldTick), so its rule and its reads are called when the build has them: PushRules.WindowHoldDrop,
-- Push.WindowGroupRead, Push.WindowGameValues, PushRules.WINDOW_ADVANCE_NEAR. Without them there is no answer and the
-- clock alone decides.
-- The group the hold counts: ours alive and not in a defend mode.
function Push.WindowHoldGroup()
	local members = {}
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() and not Fu.IsDefending(member) then
			members[#members + 1] = member
		end
	end
	return members
end
-- What the hold reads for that group on one building, as PushRules.WindowHoldDrop takes it (the same read as
-- Push.WindowHoldTick): the tier from the name (a tower may be unseen), one of the group near the seen tower, their
-- damage on it after its armor and their mean walk, its HP (game_values.lua's when unseen), its hits on the group's
-- mean HP, and a T2's backdoor protection with no creep of ours within 900 of it (npc_abilities.txt).
function Push.WindowHoldRead(members, target, windowLeft)
	local tier = tonumber(string.match(target:GetUnitName(), "_tower(%d)"))
	local s = { tier = tier, near = false, group = #members, hasData = false, windowLeft = windowLeft }
	if tier ~= 1 and tier ~= 2 then
		return s
	end
	local seen = target:CanBeSeen()
	for _, member in ipairs(seen and members or {}) do
		if GetUnitToUnitDistance(member, target) <= PushRules.WINDOW_ADVANCE_NEAR then
			s.near = true
			break
		end
	end
	local values = Push.WindowGameValues()
	local towerValues = values and values.Tower ~= nil and values.Tower[tier] or nil
	if towerValues == nil then
		return s
	end
	s.hasData = true
	local incoming, health, read = 0, 0, 0
	for _, member in ipairs(members) do
		local okTowerDps, towerDps = pcall(function()
			return member:GetActualIncomingDamage(values.TowerDps(tier) or 0, DAMAGE_TYPE_PHYSICAL)
		end)
		if okTowerDps and type(towerDps) == "number" then
			incoming, health, read = incoming + towerDps, health + member:GetHealth(), read + 1
		end
	end
	s.towerDps = read > 0 and incoming / read or 0
	s.health = read > 0 and health / read or 0
	s.windowDps, s.heroes, s.walk = Push.WindowGroupRead(members, target, towerValues)
	s.towerHp = seen and target:GetHealth() or towerValues.StatusHealth
	s.backdoor = tier >= 2
	if s.backdoor then
		local towerLoc = target:GetLocation()
		for _, creep in ipairs(towerLoc ~= nil and GetUnitList(UnitType.AlliedCreeps) or {}) do
			if
				creep ~= nil
				and not creep:IsNull()
				and creep:IsAlive()
				and GetUnitToLocationDistance(creep, towerLoc) <= 900
			then
				s.backdoor = false
				break
			end
		end
	end
	return s
end
-- Per lane of buildings ({ [lane] = building }): { why = PushRules.WindowHoldDrop's why, fallSecs = the fall time with
-- the walk or nil }. The hold reads the window up to about half a second after the pick, on the first respawn
-- (adv.minLeft): asked for WINDOW_HOLD_PICK_LEAD seconds later, so a lane right at the line is not picked and dropped.
-- An answer is kept on the window (adv.holdAnswers) for WINDOW_HOLD_ANSWER_SECONDS, the hold's own time between reads;
-- another building on the lane is asked at once. The pick can run on every desire call once the window's building fell
-- (game 136: 42-51 a second), and this read goes over our heroes and creeps.
Push.WINDOW_HOLD_PICK_LEAD = 1
Push.WINDOW_HOLD_ANSWER_SECONDS = 0.5
function Push.WindowHoldAnswers(adv, buildings)
	local answers = {}
	if PushRules.WindowHoldDrop == nil or Push.WindowGroupRead == nil or Push.WindowGameValues == nil then
		return answers
	end
	local now = DotaTime()
	local left = adv.minLeft ~= nil and adv.minLeft - Push.WINDOW_HOLD_PICK_LEAD or nil
	local kept = adv.holdAnswers or {}
	adv.holdAnswers = kept
	local members = nil
	for lane, building in pairs(buildings) do
		local name = building:GetUnitName()
		local answer = kept[lane]
		if answer == nil or answer.name ~= name or now - answer.at >= Push.WINDOW_HOLD_ANSWER_SECONDS then
			members = members or Push.WindowHoldGroup()
			local _, why, fallSecs = PushRules.WindowHoldDrop(Push.WindowHoldRead(members, building, left))
			answer = { why = why, fallSecs = fallSecs, name = name, at = now }
			kept[lane] = answer
		end
		answers[lane] = answer
	end
	return answers
end
-- The window's lane by the clock (PushRules.WindowReachLane, #12 game 132 t=2169-2218: a wipe window picked Dire's top
-- T2 about 10,800 from our heroes at our top T3, and no building took a hit). Every lane's next building gets the group's
-- time to it, walking or by TP from our nearest TP spot to it (PushRules.GroupRouteEta); a pick that does not fit the
-- window's time (while 2+ of theirs stay dead, else to the first respawn) goes to the fastest lane that does.
-- The high-ground gate moves the pick first (Push.WindowReachGate), so why= is about the lane the window keeps.
-- A T1 or T2 fits when the window hold would keep it (Push.WindowHoldAnswers, PR #550), not by the clock.
-- adv.reach keeps the chosen lane's route for the TP (Push.WindowTpTick). One line per pick:
-- [SHy-PUSH] window-reach pick= to= why=fits|reach|none-fits|no-clock|no-eta left= etas=<lane>:<s>[tp],... from=
-- gate=<the lane the gate moved the pick to, else -> holdCheck=<lane>:<the hold's why>[@<fall time>],... (-: a build
-- without that hold; error: its read failed, the clock decided).
function Push.WindowReachPick(adv, pick, bot)
	adv.reach = nil
	-- Windows on the respawn clock only (wipe, dead2, dead3; an Aegis or kept window has no clock to fit).
	local head = string.sub(tostring(adv.why or ""), 1, 4)
	if head ~= "wipe" and not PushRules.IsDeadWindow(adv.why) then
		return pick
	end
	local left = adv.deadHgLeft or adv.firstLeft
	local group = Push.DeadHgGroup()
	if left == nil or group.alive == 0 then
		return pick
	end
	local picked = pick
	local refused
	pick, refused = Push.WindowReachGate(adv, picked, group)
	local lanes, parts, buildings = {}, {}, {}
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local building = getLaneTargetBuilding(lane)
		if Push.IsBuildingStanding(building) then
			buildings[lane] = building
			local location = building:GetLocation()
			-- The landing by the lane path (live game 190); GroupRouteEta multiplies by WINDOW_PATH_FACTOR, so the path
			-- goes in divided by it.
			local tpTo, tpPath, tpName = Push.WindowTpSpot(location, lane)
			local tpDist = tpPath ~= nil and tpPath / PushRules.WINDOW_PATH_FACTOR or nil
			local eta, tpCount = PushRules.GroupRouteEta(group.members, location.x, location.y, tpDist)
			lanes[lane] = {
				eta = eta,
				tp = tpCount > 0,
				tpTo = tpTo,
				tpPath = tpPath,
				tpName = tpName,
				refused = refused[lane],
			}
			parts[#parts + 1] = string.format("%d:%.0f%s", lane, eta, tpCount > 0 and "tp" or "")
		end
	end
	-- Another PR's code answers: an error there leaves the clock's rule.
	local okHold, holds = pcall(Push.WindowHoldAnswers, adv, buildings)
	local checks = {}
	for lane = 1, 3 do
		local answer = okHold and holds[lane] or nil
		if answer ~= nil and lanes[lane] ~= nil then
			lanes[lane].hold = answer.why
			local fall = answer.fallSecs ~= nil and string.format("@%.1f", answer.fallSecs) or ""
			checks[#checks + 1] = string.format("%d:%s%s", lane, tostring(answer.why), fall)
		end
	end
	local holdCheck = okHold and (#checks > 0 and table.concat(checks, ",") or "-") or "error"
	local reach, why = PushRules.WindowReachLane({ pick = pick, left = left, lanes = lanes })
	local info = lanes[reach]
	if info ~= nil then
		adv.reach = { lane = reach, tp = info.tp, tpTo = info.tpTo, tpPath = info.tpPath, tpName = info.tpName }
	end
	-- One line per change of pick / lane / why in this window (game 136: 3146 identical lines, 42-51 per second
	-- from t=2766, because every caller printed).
	local logKey = tostring(picked) .. ">" .. tostring(reach) .. ":" .. tostring(why)
	if (bot == nil or not Fu.IsMeepoClone(bot)) and adv.reachLogKey ~= logKey then
		adv.reachLogKey = logKey
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-reach pick=%s to=%s why=%s left=%.0f etas=%s from=%s gate=%s holdCheck=%s",
				DotaTime(),
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				tostring(picked),
				tostring(reach),
				why,
				left,
				#parts > 0 and table.concat(parts, ",") or "-",
				bot ~= nil and ShortHeroName(bot) or "-",
				pick ~= picked and tostring(pick) or "-",
				holdCheck
			)
		)
	end
	return reach
end
-- The window's TP route for this bot (#12, game 132 fix): the window's lane was picked with a TP route
-- (Push.WindowReachPick) and this bot's own route to its building is the TP one (PushRules.RouteEta). Stamps
-- bot._windowTp = { at =, lane =, to = } for the TP rule (ability_item_usage_generic.lua Usage.WindowTpTo), which then
-- TPs to our TP spot nearest the building; the wipe's TP hold stays off meanwhile. Returns true while it does.
-- [SHy-PUSH] window-tp lane= to= walk= tp= hp= (at most every 10s per bot).
function Push.WindowTpTick(bot, lane, now)
	local adv = advantageByTeam[GetTeam()]
	local reach = adv ~= nil and adv.desire ~= nil and adv.reach or nil
	if reach == nil or not reach.tp or reach.tpTo == nil or reach.lane ~= lane or adv.lane ~= lane then
		return false
	end
	local target = adv.laneTarget
	if not Push.IsBuildingStanding(target) or bot:HasModifier("modifier_teleporting") then
		return false
	end
	local location = target:GetLocation()
	-- Both routes by the lane path (live game 190): the bot's walk along the lane, and the TP (channel and cast) plus the
	-- landing's walk. The TP only when it saves WINDOW_TP_MIN_SAVE seconds (PushRules.WindowTpDecision).
	local pace = math.max(200, bot:GetCurrentMovementSpeed() or 0)
	local walkPath = Push.LanePathDist(lane, bot:GetLocation(), location)
	local tpPath = reach.tpPath or Fu.GetLocationToLocationDistance(reach.tpTo, location) * PushRules.WINDOW_PATH_FACTOR
	local walkSecs = math.max(0, walkPath - PushRules.GROUP_ETA_REACH) / pace
	local tpSecs = PushRules.TP_CHANNEL_SECONDS
		+ PushRules.WINDOW_TP_EXTRA
		+ math.max(0, tpPath - PushRules.GROUP_ETA_REACH) / pace
	local decision = PushRules.WindowTpDecision(walkSecs, tpSecs)
	-- "faster" only when the TP can go now (PushRules.WindowTpBlock, games 191-192); else why= names the blocker.
	local offered = decision == "faster"
	if offered then
		local tp = Fu.GetItem2(bot, "item_tpscroll") or Fu.GetItem2(bot, "item_travel_boots")
		local blocked = PushRules.WindowTpBlock({
			hasTp = tp ~= nil,
			tpReady = tp ~= nil and Fu.CanCastAbility(tp),
			now = now,
			holdUntil = bot._noTpUntil,
			enemiesNear = #(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}),
			pushMode = Fu.IsPushing(bot),
		})
		if blocked ~= nil then
			decision = blocked
			offered = blocked == "mode"
		end
	end
	-- [SHy-PUSH] window-tp pick= why=faster|walk|no-scroll|cd|hold|enemies|mode walkSecs= tpSecs= lane= to= hp= : at most
	-- every 10s per bot, and on a change of the decision.
	if (now >= (bot._windowTpLogAt or -999) or bot._windowTpLogWhy ~= decision) and not Fu.IsMeepoClone(bot) then
		bot._windowTpLogAt, bot._windowTpLogWhy = now + 10, decision
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-tp pick=%s why=%s walkSecs=%.0f tpSecs=%.0f lane=%s to=%.0f,%.0f hp=%.2f",
				now,
				ShortHeroName(bot),
				tostring(reach.tpName or "-"),
				decision,
				walkSecs,
				tpSecs,
				tostring(lane),
				reach.tpTo.x,
				reach.tpTo.y,
				Fu.GetHP(bot)
			)
		)
	end
	if not offered then
		return false
	end
	bot._windowTp = { at = now, lane = lane, to = reach.tpTo }
	return true
end
-- The wipe's TP hold for this bot (PushRules.WipeTpHold): within reach of our lane front, unless that front is in our
-- own half (game 132 fix). [SHy-PUSH] wipe-tp-lift why=front-own-half lane= dist= hp= (at most every 10s per bot).
function Push.WipeTpHoldNow(bot, lane, now)
	local front = GetLaneFrontLocation(GetTeam(), lane, 0)
	local frontDist = GetUnitToLocationDistance(bot, front)
	local ownAncient, enemyAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
	local frontOwnHalf = ownAncient ~= nil
		and enemyAncient ~= nil
		and GetUnitToLocationDistance(ownAncient, front) < GetUnitToLocationDistance(enemyAncient, front)
	local hold, why = PushRules.WipeTpHold({ frontDist = frontDist, frontOwnHalf = frontOwnHalf })
	if why == "front-own-half" and now >= (bot._wipeTpLiftLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._wipeTpLiftLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s wipe-tp-lift why=%s lane=%s dist=%.0f hp=%.2f",
				now,
				ShortHeroName(bot),
				why,
				tostring(lane),
				frontDist,
				Fu.GetHP(bot)
			)
		)
	end
	return hold
end
-- How many living allies are closer to `location` than this bot (0 = the closest).
local function AllyRankTo(bot, location)
	local myDist = GetUnitToLocationDistance(bot, location)
	local closer = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member ~= bot
			and member:IsAlive()
			and GetUnitToLocationDistance(member, location) < myDist
		then
			closer = closer + 1
		end
	end
	return closer
end
-- The caps that lowered maxPushDesire in this GetPushDesireHelper call, for the lock-capped and advantage-push lines
-- (`src=`).
local pushCapSrc = ""
local function LogAdvantagePush(bot, lane, adv, desire, allies, gameState)
	if DotaTime() < (bot._advPushLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._advPushLogAt = DotaTime() + 8
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s advantage-push lane=%s why=%s dead=%d deadLong=%d respawnLeft=%s aegis=%s alive=%d/%d desire=%.2f hp=%.2f allies=%d src=%s",
			DotaTime(),
			ShortHeroName(bot),
			tostring(lane),
			tostring(adv.why),
			adv.dead or 0,
			adv.deadLong or 0,
			adv.minLeft ~= nil and string.format("%.0f", adv.minLeft) or "-",
			tostring(gameState.hasAegis == true),
			gameState.aliveAllyCount or 0,
			gameState.aliveEnemyCount or 0,
			desire,
			Fu.GetHP(bot),
			allies,
			pushCapSrc == "" and "-" or pushCapSrc
		)
	)
end
-- A bot joins a group push with every enemy alive (PushRules.FiveAliveCap), with the cap's inputs.
local function LogGroupJoin(bot, lane, why, desire, rank, joiners, inputs)
	if DotaTime() < (bot._groupJoinLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._groupJoinLogAt = DotaTime() + 8
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s group-join lane=%s why=%s desire=%.2f rank=%d/%d nwLead=%d lvlLead=%.1f tier=%d alive=%d/%d",
			DotaTime(),
			ShortHeroName(bot),
			tostring(lane),
			tostring(why),
			desire,
			rank + 1,
			joiners,
			math.floor(inputs.nwLead or 0),
			inputs.levelLead or 0,
			inputs.tier or 0,
			inputs.alliesAlive or 0,
			inputs.enemiesAlive or 0
		)
	)
end
-- A bot on a wave claim is left out of an all-alive group push (PushRules.GroupJoinClaimSkip; #12, game 243
-- t=1302-1315). HeldBy, not ClaimFor: asking ClaimFor would take the claim from the push mode. By name, so not for a
-- Meepo clone (ClaimFor gives a clone none). Line: group-join-skip, once per 5 s per bot.
function Push.WaveClaimJoinSkip(bot, lane)
	if Fu.IsMeepoClone(bot) then
		return false
	end
	local claim = require(GetScriptDirectory() .. "/lib/systems/wave_watch").HeldBy(bot)
	local now = DotaTime()
	local claimAcked = claim ~= nil and claim.acked == true
	local why = PushRules.GroupJoinClaimSkip({
		claimAcked = claimAcked,
		teleporting = bot:HasModifier("modifier_teleporting") or bot:IsChanneling(),
		claimAge = bot._waveClaimTpAt ~= nil and now - bot._waveClaimTpAt or nil,
	})
	if why == nil then
		return false
	end
	if now >= (bot._groupJoinSkipLogAt or -999) then
		bot._groupJoinSkipLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s group-join-skip why=%s lane=%s claimLane=%s tier=%s age=%.1f",
				now,
				ShortHeroName(bot),
				why,
				tostring(lane),
				claimAcked and tostring(claim.lane) or "-",
				claimAcked and tostring(claim.tier) or "-",
				-- Seconds since the claim was taken (wave-claim-tp: since the farm mode last held it).
				claimAcked and now - (claim.ackAt or claim.at or now) or now - (bot._waveClaimTpAt or now)
			)
		)
	end
	return true
end
local getGlobalGameState = Cache.getGlobalGameState
local getGlobalLocationState = Cache.getGlobalLocationState
local getCachedAlliesNearLoc = Cache.getCachedAlliesNearLoc
local getCachedEnemiesNearLoc = Cache.getCachedEnemiesNearLoc
local autoCleanupCache = Cache.autoCleanupCache
local NativeOperators = require(GetScriptDirectory() .. "/lib/vendor/native_operators")
local add = NativeOperators.add
local CacheKeys = require(GetScriptDirectory() .. "/lib/systems/cache_keys")
local function CapPush(value, src)
	if value < maxPushDesire then
		maxPushDesire = value
		pushCapSrc = pushCapSrc == "" and src or (pushCapSrc .. "+" .. src)
	end
end
-- Both enemy T4s down (their Ancient can be hit) and us ahead (2000+ net worth or 1+ average level, as in
-- PushRules.FiveAliveCap). Per team, read at most every 1s.
local ancientOpenByTeam = {}
local function AncientOpenAndAhead(gameState)
	local team = GetTeam()
	local cached = ancientOpenByTeam[team]
	if cached ~= nil and DotaTime() - cached.at < 1 then
		return cached.open, cached.ahead
	end
	local enemyTeam = GetOpposingTeam()
	local base1, base2 = GetTower(enemyTeam, Tower.Base1), GetTower(enemyTeam, Tower.Base2)
	local open = (base1 == nil or not base1:IsAlive()) and (base2 == nil or not base2:IsAlive())
	local ahead = (gameState.teamNetworth or 0) - (gameState.enemyNetworth or 0) >= 2000
		or (gameState.averageLevel or 0) - Fu.GetAverageLevel(true) >= 1
	ancientOpenByTeam[team] = { at = DotaTime(), open = open, ahead = ahead }
	return open, ahead
end
-- A spot below the enemy high ground on `lane` (#12 hg-gather): back along our lane front until it is 5200+ from
-- their fountain (the high-ground cap looks 5000 around it) and out of every live enemy T3 / T4's range + 300.
-- Per team and lane, every 3s. nil when no point up to 4000 back qualifies.
local gatherSpotCache = {}
local function HgGatherSpot(team, lane, enemyFountain)
	local key = team * 10 + lane
	local cached = gatherSpotCache[key]
	if cached ~= nil and DotaTime() - cached.at < 3 then
		return cached.spot
	end
	local enemyTeam = GetOpposingTeam()
	local towers = {}
	for _, towerId in ipairs({ Tower.Top3, Tower.Mid3, Tower.Bot3, Tower.Base1, Tower.Base2 }) do
		local tower = GetTower(enemyTeam, towerId)
		if tower ~= nil and tower:IsAlive() then
			towers[#towers + 1] = tower
		end
	end
	local spot = nil
	for back = 800, 4000, 400 do
		local location = GetLaneFrontLocation(team, lane, -back)
		if getLocationToLocationDistance(location, enemyFountain) >= 5200 then
			local safe = true
			for _, tower in ipairs(towers) do
				if GetUnitToLocationDistance(tower, location) < (tower:GetAttackRange() or 700) + 300 then
					safe = false
					break
				end
			end
			if safe then
				spot = location
				break
			end
		end
	end
	gatherSpotCache[key] = { at = DotaTime(), spot = spot }
	return spot
end
-- The high-ground cap or a gather below it (PushRules.HgGather) for this bot on this lane, with the state it keeps
-- per lane (bot._hgGather[lane]: since, releasedUntil, coolUntil) and the gather PushThink walks to
-- (bot._hgGatherActive: lane, at, spot). Returns "none", "go", "cap" or "gather".
-- Lines: hg-gather (throttled), hg-gather-go, hg-gather-give-up.
-- One gather lane per team (game 069 45:57-46:42: four bots gathered for three lanes and nobody met). Game 085 50:43:
-- the first bot that asked set it (Ringmaster, 15000 away, picked bot) and the three heroes at the mid T3 were capped
-- to 0.15. Now the lane is worked out from the team's positions (PushRules.HgGatherLane: most allies at a lane's
-- front, then the advantage push's lane), the same for every bot; a gathering bot within 4000 of its spot keeps it
-- (it lapses 3s after the last one), a farther one never sets it; and a lane whose group is already there goes
-- (PushRules.HgGather's "go" checks come before the other-lane cap). Line: hg-gather-lane (per team, on change).
local gatherLaneByTeam = {}
local GATHER_SET_DIST = 4000
local GATHER_FRONT_RADIUS = 3000
local gatherPickByTeam = {}
local function TeamGatherLane(bot, team, enemyFountain)
	local now = DotaTime()
	local pick = gatherPickByTeam[team]
	if pick ~= nil and now - pick.at < 1 and now >= pick.at then
		return pick
	end
	local counts, hgLanes, fronts, spots = {}, {}, {}, {}
	for lane = 1, 3 do
		counts[lane] = 0
		fronts[lane] = GetLaneFrontLocation(team, lane, 0)
		hgLanes[lane] = getLocationToLocationDistance(fronts[lane], enemyFountain) < 5000
		spots[lane] = hgLanes[lane] and HgGatherSpot(team, lane, enemyFountain) or nil
	end
	-- Each ally counts once, for the lane whose front (or gather spot) is nearest, when within reach of it: the three
	-- fronts at their T3s can be closer than 3000 to each other.
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() and not member:IsIllusion() then
			local bestLane, bestDist = nil, math.huge
			for lane = 1, 3 do
				local dist = GetUnitToLocationDistance(member, fronts[lane])
				if dist > GATHER_FRONT_RADIUS then
					dist = math.huge
				end
				if spots[lane] ~= nil then
					local spotDist = GetUnitToLocationDistance(member, spots[lane])
					if spotDist <= 1600 and spotDist < dist then
						dist = spotDist
					end
				end
				if dist < bestDist then
					bestLane, bestDist = lane, dist
				end
			end
			if bestLane ~= nil then
				counts[bestLane] = counts[bestLane] + 1
			end
		end
	end
	local kept = gatherLaneByTeam[team]
	local keptLane = kept ~= nil and now - kept.at <= 3 and now >= kept.at and kept.lane or nil
	-- The team's own pick holds HG_GATHER_KEEP seconds from its last change (game 101 t=1878-1916: it flipped four
	-- times in 11s).
	if pick ~= nil and now - (pick.since or -999) < PushRules.HG_GATHER_KEEP and now >= (pick.since or -999) then
		keptLane = pick.lane
	end
	local advLane = lockedPushLane ~= nil and now < (lockedPushLaneUntil or -999) and lockedPushLane or nil
	-- In an advantage window its locked lane (WindowLane) breaks a tie, as the bot-only lock does.
	local windowAdv = advantageByTeam[team]
	if advLane == nil and windowAdv ~= nil and windowAdv.desire ~= nil and now - (windowAdv.at or -999) <= 2 then
		advLane = windowAdv.lane
	end
	-- Without a window the running strength push's lane (Push.InStrengthPush gathers its bots there).
	if advLane == nil then
		advLane = Push.StrengthPushLane(team)
	end
	local lane, why = PushRules.HgGatherLane({ counts = counts, kept = keptLane, advLane = advLane, hgLanes = hgLanes })
	local was = pick ~= nil and pick.lane or nil
	-- In an advantage window the lane the team opened (T3 down, a barracks of it standing and hit) stays the gather
	-- lane while its barracks stand (#324, game 099 t=2199: `hg-gather-lane pick=2 why=most-allies counts=1/2/0` took
	-- the gather mid while the top barracks stood). WindowStay.GatherOpenedLane: the window's lane when it is opened,
	-- else the last pick while it is open with ours there (game 239 t=2762-2800: the gather sat on an opened bot lane
	-- with none of ours while the window pushed mid).
	local windowLane = nil
	if windowAdv ~= nil and windowAdv.desire ~= nil and now - (windowAdv.at or -999) <= 2 then
		windowLane = windowAdv.lane
		local opened, openedWhy =
			require(GetScriptDirectory() .. "/lib/systems/window_stay").GatherOpenedLane(was, counts, windowLane)
		if opened ~= nil and opened ~= lane then
			lane, why = opened, openedWhy
		end
	end
	local since = (pick ~= nil and lane == was) and pick.since or now
	pick =
		{ at = now, lane = lane, why = why, counts = counts, logAt = pick ~= nil and pick.logAt or -999, since = since }
	gatherPickByTeam[team] = pick
	if (lane ~= was or now >= pick.logAt + 10) and not Fu.IsMeepoClone(bot) then
		pick.logAt = now
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s hg-gather-lane pick=%d why=%s allies=%d counts=%d/%d/%d adv=%s kept=%s from=%s was=%s win=%s",
				now,
				team == TEAM_DIRE and "dire" or "radiant",
				lane,
				why,
				counts[lane] or 0,
				counts[1],
				counts[2],
				counts[3],
				tostring(advLane or "-"),
				tostring(keptLane or "-"),
				ShortHeroName(bot),
				tostring(was or "-"),
				tostring(windowLane or "-")
			)
		)
	end
	return pick
end
-- The ordinary push's high-ground go needs a ready group (#12, game 122 second task; PushRules.HgReady, the dead
-- window's readiness). The group: our heroes alive within GATHER_FRONT_RADIUS of this lane's front (those going up).
-- A refusal holds for PushRules.HG_READY_HOLD seconds. Read once per frame per team and lane. Returns { ok =, why =,
-- n =, avgHp =, minHp =, far = }. Line (per team and lane, when a hold starts):
-- [SHy-PUSH] hg-ready-hold why=hg-not-ready lane= n= avgHp= minHp= far= from= farWho=.
-- farWho= (game 314 t=2914-2954, #327 item 62): each far member as hero:human|bot:distance from the group's centre, "-"
-- for none. There three bots waited at the mid rim for 39 s with far=1 while a human split-pushed the top T3; the field
-- names who the hold waits for. Built only when the line prints.
Push.hgReadyByTeam = {}
function Push.HgReadyRead(bot, lane, front)
	local team = GetTeam()
	local now = DotaTime()
	Push.hgReadyByTeam[team] = Push.hgReadyByTeam[team] or {}
	local state = Push.hgReadyByTeam[team][lane]
	if state ~= nil and state.at == now then
		return state
	end
	local hps, xs, ys, units = {}, {}, {}, {}
	for slot = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and not member:IsIllusion()
			and GetUnitToLocationDistance(member, front) <= GATHER_FRONT_RADIUS
		then
			local loc = member:GetLocation()
			hps[#hps + 1], xs[#xs + 1], ys[#ys + 1], units[#units + 1] = Fu.GetHP(member), loc.x, loc.y, member
		end
	end
	-- A human far from the bots at the front is not waited for (2026-12-29 decision, Push.HgReadyDropFarHumans).
	Push.HgReadyDropFarHumans(bot, team, lane, front, hps, xs, ys)
	local n, hpSum, minHp, cx, cy, far = #hps, 0, 1, 0, 0, 0
	for i = 1, n do
		hpSum, minHp, cx, cy = hpSum + hps[i], math.min(minHp, hps[i]), cx + xs[i], cy + ys[i]
	end
	if n > 0 then
		cx, cy = cx / n, cy / n
		for i = 1, n do
			if math.sqrt((xs[i] - cx) ^ 2 + (ys[i] - cy) ^ 2) > PushRules.AEGIS_HG_GROUP then
				far = far + 1
			end
		end
	end
	local read = { at = now, n = n, avgHp = n > 0 and hpSum / n or 0, minHp = n > 0 and minHp or 0, far = far }
	-- Nobody at the front yet: nothing to judge (the bot is still walking there).
	local ok, why = true, "ready"
	if n > 0 then
		ok, why = PushRules.HgReady({ alive = n, avgHp = read.avgHp, minHp = read.minHp, far = far })
	end
	local holdUntil = state ~= nil and state.holdUntil or nil
	if not ok then
		if holdUntil == nil or now >= holdUntil then
			-- Each hero by its own spot, not by index: a filter may drop members from hps / xs / ys (#87's
			-- Push.HgReadyDropFarHumans compacts them, not units), so only a unit whose spot is still in the read counts.
			local farWho = {}
			for _, unit in ipairs(units) do
				local loc = unit:GetLocation()
				local kept = false
				for i = 1, n do
					if xs[i] == loc.x and ys[i] == loc.y then
						kept = true
						break
					end
				end
				local apart = math.sqrt((loc.x - cx) ^ 2 + (loc.y - cy) ^ 2)
				if kept and apart > PushRules.AEGIS_HG_GROUP then
					local okBot, isBot = pcall(IsPlayerBot, unit:GetPlayerID())
					farWho[#farWho + 1] = string.format(
						"%s:%s:%.0f",
						ShortHeroName(unit),
						okBot and (isBot and "bot" or "human") or "-",
						apart
					)
				end
			end
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s hg-ready-hold why=%s lane=%s n=%d avgHp=%.2f minHp=%.2f far=%d from=%s farWho=%s",
					now,
					team == TEAM_DIRE and "dire" or "radiant",
					why,
					tostring(lane),
					n,
					read.avgHp,
					read.minHp,
					far,
					ShortHeroName(bot),
					#farWho > 0 and table.concat(farWho, ",") or "-"
				)
			)
		end
		holdUntil = now + PushRules.HG_READY_HOLD
	elseif holdUntil ~= nil and now < holdUntil then
		ok, why = false, "hg-not-ready"
	else
		holdUntil = nil
	end
	read.ok, read.why, read.holdUntil = ok, why, holdUntil
	Push.hgReadyByTeam[team][lane] = read
	return read
end
local function ReadHgGather(bot, lane, s)
	local now = DotaTime()
	local active = bot._hgGatherActive
	if active ~= nil and active.lane ~= lane and now - (active.at or -999) <= 1 then
		-- Gathering for another lane this think: this one stays capped.
		return "cap"
	end
	local teamPick = TeamGatherLane(bot, s.team, s.enemyFountain)
	bot._hgGather = bot._hgGather or {}
	local state = bot._hgGather[lane]
	-- A gap of 5s+ without a push think on this lane (the bot died, or did something else): start over (game 069:
	-- Axe's gather from 2493 outlived his death at 2538 and read waited=212 at 2705).
	if state == nil or now - (state.seenAt or -999) > 5 then
		state = {}
		bot._hgGather[lane] = state
	end
	state.seenAt = now
	local spot = s.groupAllowed and HgGatherSpot(s.team, lane, s.enemyFountain) or nil
	local atSpot = spot ~= nil and #getCachedAlliesNearLoc(spot, 1600) or nil
	local mode = PushRules.HgGather({
		nearEnemyFountain = true,
		enemiesAlive = s.enemiesAlive,
		alliesAlive = s.alliesAlive,
		alliesNear = s.alliesNear,
		atSpot = atSpot,
		need = s.need,
		groupAllowed = s.groupAllowed,
		released = now < (state.releasedUntil or -999),
		gatherAge = state.since ~= nil and now - state.since or 0,
		coolDown = now < (state.coolUntil or -999),
		atFront = teamPick.counts[lane] or 0,
		otherLane = teamPick.lane ~= lane,
	})
	local name = ShortHeroName(bot)
	if mode == "go" then
		local atFront = teamPick.counts[lane] or 0
		local groupUp = atFront >= 3 and s.enemiesAlive <= atFront
		if s.alliesNear >= s.need or (atSpot or 0) >= s.need or groupUp then
			if state.since ~= nil then
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s hg-gather-go lane=%s need=%d atSpot=%d allies=%d front=%d waited=%.0f why=%s",
						now,
						name,
						tostring(lane),
						s.need,
						atSpot or 0,
						s.alliesNear,
						atFront,
						now - state.since,
						tostring(s.why)
					)
				)
			end
			state.releasedUntil = now + 12
		end
		state.since = nil
		bot._hgGatherActive = nil
	elseif mode == "gather" then
		state.since = state.since or now
		local gatherWindow = advantageByTeam[s.team]
		bot._hgGatherActive = {
			lane = lane,
			at = now,
			spot = spot,
			enemiesAlive = s.enemiesAlive,
			windowOn = gatherWindow ~= nil and gatherWindow.desire ~= nil,
		}
		if GetUnitToLocationDistance(bot, spot) <= GATHER_SET_DIST then
			gatherLaneByTeam[s.team] = { lane = lane, at = now }
		end
		if now >= (state.logAt or -999) and not Fu.IsMeepoClone(bot) then
			state.logAt = now + 6
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s hg-gather lane=%s need=%d atSpot=%d allies=%d dist=%d age=%.0f alive=%d/%d why=%s",
					now,
					name,
					tostring(lane),
					s.need,
					atSpot or 0,
					s.alliesNear,
					math.floor(GetUnitToLocationDistance(bot, spot)),
					now - state.since,
					s.alliesAlive,
					s.enemiesAlive,
					tostring(s.why)
				)
			)
		end
	else
		local gaveUp = state.since ~= nil and now - state.since > 45
		if gaveUp then
			state.coolUntil = now + 30
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s hg-gather-give-up lane=%s need=%d atSpot=%d waited=%.0f",
					now,
					name,
					tostring(lane),
					s.need,
					atSpot or 0,
					now - state.since
				)
			)
		end
		state.since = nil
		if active ~= nil and active.lane == lane then
			bot._hgGatherActive = nil
			Push.HgGatherEnded(bot, lane, active, gaveUp)
		end
	end
	return mode
end
-- Both of their T4s down (#87 / #327, the maintainer's decision of 2026-12-29, Q49): the ordinary push's high-ground
-- go does not wait for a ready group (Push.HgReadyRead is not read). Game 322 t=3690: Dire, 5 alive against 4 with
-- Radiant's Ancient open at 59%, read `hg-ready-hold why=hg-not-ready lane=2 n=4 far=1` and capped all five at 0.15;
-- the hold gathers for the fight at the T4s, which are gone. Line, per team and lane once per HG_READY_SKIP_LOG_SECONDS:
-- [SHy-PUSH] hg-ready-skip why=t4s-down lane= from=.
Push.HG_READY_SKIP_LOG_SECONDS = 15
Push.hgReadySkipLogAt = {}
-- Push.HgReadyRead's members (alive, not an illusion, within GATHER_FRONT_RADIUS of the front, in team-slot order, as
-- read there): a human more than PushRules.AEGIS_HG_GROUP from the bots' centre is taken out of hps, xs and ys
-- (PushRules.HgReadyKeep; #87 / #327 item 62, the maintainer's decision of 2026-12-29: "high-ground wait: correct,
-- don't count for human far away"). One more pass over the five slots, only on the once-per-frame read of a lane whose
-- go is asked. Line, per team and lane once per HG_READY_SKIP_LOG_SECONDS: [SHy-PUSH] hg-ready-human-skip lane= who=
-- n= from= (who: each human left out, hero:distance to the bots' centre; n: the members still counted).
Push.hgReadyHumanLogAt = {}
function Push.HgReadyDropFarHumans(bot, team, lane, front, hps, xs, ys)
	local humans, names = {}, {}
	for slot = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and not member:IsIllusion()
			and GetUnitToLocationDistance(member, front) <= GATHER_FRONT_RADIUS
		then
			local okBot, isBot = pcall(IsPlayerBot, member:GetPlayerID())
			humans[#humans + 1] = okBot and isBot == false
			names[#names + 1] = member
		end
	end
	if #humans ~= #xs then
		return
	end
	local keep, apart = PushRules.HgReadyKeep(xs, ys, humans)
	local kept, left = 0, nil
	for i = 1, #humans do
		if keep[i] then
			kept = kept + 1
			hps[kept], xs[kept], ys[kept] = hps[i], xs[i], ys[i]
		else
			left = left or {}
			left[#left + 1] = string.format("%s:%.0f", ShortHeroName(names[i]), apart[i] or -1)
		end
	end
	for i = #hps, kept + 1, -1 do
		hps[i], xs[i], ys[i] = nil, nil, nil
	end
	if left == nil then
		return
	end
	local now = DotaTime()
	local key = team * 10 + (lane or 0)
	local last = Push.hgReadyHumanLogAt[key]
	if last ~= nil and now >= last and now - last < Push.HG_READY_SKIP_LOG_SECONDS then
		return
	end
	Push.hgReadyHumanLogAt[key] = now
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s hg-ready-human-skip lane=%s who=%s n=%d from=%s",
			now,
			team == TEAM_DIRE and "dire" or "radiant",
			tostring(lane),
			table.concat(left, ","),
			kept,
			ShortHeroName(bot)
		)
	)
end
function Push.LogHgReadySkip(bot, lane)
	local team = GetTeam()
	local now = DotaTime()
	local key = team * 10 + (lane or 0)
	local last = Push.hgReadySkipLogAt[key]
	if last ~= nil and now >= last and now - last < Push.HG_READY_SKIP_LOG_SECONDS then
		return
	end
	Push.hgReadySkipLogAt[key] = now
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s hg-ready-skip why=t4s-down lane=%s from=%s",
			now,
			team == TEAM_DIRE and "dire" or "radiant",
			tostring(lane),
			ShortHeroName(bot)
		)
	)
end
function refreshThreatState(team)
	local gameTime = GameTime()
	if math.floor(gameTime * 10) == lastThreatTick then
		return
	end
	lastThreatTick = math.floor(gameTime * 10)
	local gameState = getGlobalGameState()
	local ourAncient = gameState.ourAncient
	enemyHeroesAtAncient = ourAncient ~= nil
			and Fu.Utils.CountEnemyHeroesNear(ourAncient:GetLocation(), ancientThreatRadius)
		or 0
	enemyHeroesOnHighGround = Fu.Utils.CountEnemyHeroesOnHighGround(team)
	baseThreat = ReadBaseThreat(ourAncient, enemyHeroesAtAncient, enemyHeroesOnHighGround)
	laneFrontHasEnemies = {}
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local laneFrontLocation = GetLaneFrontLocation(team, lane, 0)
		laneFrontHasEnemies[lane] = Push.LaneFrontBlocked(team, lane, laneFrontLocation)
	end
	local gameStates = Fu.Utils.GameStates
	wasDefendPinged = gameStates ~= nil
		and gameStates.defendPings ~= nil
		and gameTime - gameStates.defendPings.pingedTime <= 5
	recentDefendTime = (gameStates or {}).recentDefendTime or 0
	teamPushLane = nil
end
-- Lane-front gate (#12, game 084 43:52-43:59; bots/lib/systems/tempo_rules.lua LaneFrontBlocks): 2+ enemy heroes
-- within 2200 of the lane front block the lane's push only when they outnumber our heroes there (within 2200, or in
-- that lane's push mode within 4000: walking in), or when we have fewer alive. It used to block on 2 enemies whatever
-- our numbers. The ally count is read only with 2+ enemies there, at most once per second per lane.
-- Logs (per team and lane, on change, repeated every 15s): [SHy-PUSH] push-gate why=lane-front-enemies / push-keep
-- why=outnumber.
-- The enemies count on the same ground as the allies (#12, game 099 23:09-23:22: `push-keep why=outnumber enemies=2
-- allies=5` while the Glyph wait read 4 enemies at the target T2 and four of ours died there): enemy heroes seen in the
-- last 5s within 2200 of the lane front or of the lane's target building (where its defenders stand, as our walkers
-- stand on the way in), each counted once (Push.LaneFrontEnemies); at least the visible count it used before.
local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
local LANE_FRONT_RADIUS = 2200
local LANE_FRONT_WALK_IN = 4000
local LANE_PUSH_MODE = {
	[Lane.Top] = BotMode.PushTowerTop,
	[Lane.Mid] = BotMode.PushTowerMid,
	[Lane.Bot] = BotMode.PushTowerBot,
}
local laneFrontAllies, laneFrontLog = {}, {}
local function CountLaneFrontAllies(lane, laneFrontLocation)
	local count = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local dist = GetUnitToLocationDistance(ally, laneFrontLocation)
			if
				dist <= LANE_FRONT_RADIUS
				or dist <= LANE_FRONT_WALK_IN and ally:GetActiveMode() == LANE_PUSH_MODE[lane]
			then
				count = count + 1
			end
		end
	end
	return count
end
local function LogLaneFront(team, lane, why, enemies, allies, aliveUs, aliveThem, visible)
	local now = DotaTime()
	local byTeam = laneFrontLog[team] or {}
	laneFrontLog[team] = byTeam
	local last = byTeam[lane] or { why = nil, at = -999 }
	local changed = last.why ~= why
	if changed and now - last.at < 3 or not changed and (why == nil or now - last.at < 15) then
		return
	end
	byTeam[lane] = { why = why, at = now }
	if why == nil then
		return
	end
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s %s lane=%d enemies=%d allies=%d alive=%d/%d visible=%d",
			now,
			team == TEAM_DIRE and "dire" or "radiant",
			(why == "outnumber" or why == "alive-lead") and ("push-keep why=" .. why)
				or ("push-gate why=lane-front-enemies gate=" .. tostring(why)),
			lane,
			enemies,
			allies,
			aliveUs,
			aliveThem,
			visible or enemies
		)
	)
end
-- Enemy players alive and seen in the last 5s within LANE_FRONT_RADIUS of the lane front or of the lane's target
-- building (when that is within LANE_FRONT_WALK_IN of the front), each once. Returns the count (at least the visible
-- heroes near the front) and that visible count.
local laneFrontSeen = {}
function Push.LaneFrontEnemies(lane, laneFrontLocation)
	local visible = Fu.Utils.CountEnemyHeroesNear(laneFrontLocation, LANE_FRONT_RADIUS)
	-- The last-seen count once a second per team and lane, as the ally count.
	local now = DotaTime()
	local cacheKey = GetTeam() * 10 + lane
	local cached = laneFrontSeen[cacheKey]
	if cached ~= nil and now - cached.at < 1 and now >= cached.at then
		return math.max(visible, cached.seen), visible
	end
	local target = getLaneTargetBuilding(lane)
	local targetLocation = target ~= nil and not target:IsNull() and target:GetLocation() or nil
	-- Only a target the push reaches soon: within the allies' walk-in radius of the front.
	if
		targetLocation ~= nil
		and getLocationToLocationDistance(targetLocation, laneFrontLocation) > LANE_FRONT_WALK_IN
	then
		targetLocation = nil
	end
	local seen = 0
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local last = info ~= nil and info[1] or nil
			if last ~= nil and last.location ~= nil and (last.time_since_seen or 99) <= 5 then
				if
					getLocationToLocationDistance(last.location, laneFrontLocation) <= LANE_FRONT_RADIUS
					or targetLocation ~= nil
						and getLocationToLocationDistance(last.location, targetLocation) <= LANE_FRONT_RADIUS
				then
					seen = seen + 1
				end
			end
		end
	end
	laneFrontSeen[cacheKey] = { at = now, seen = seen }
	return math.max(visible, seen), visible
end
function Push.LaneFrontBlocked(team, lane, laneFrontLocation)
	local enemies, visible = Push.LaneFrontEnemies(lane, laneFrontLocation)
	if enemies < TempoRules.LANE_FRONT_MIN_ENEMIES then
		LogLaneFront(team, lane, nil, enemies, 0, 0, 0)
		return false
	end
	local now = DotaTime()
	local byTeam = laneFrontAllies[team] or {}
	laneFrontAllies[team] = byTeam
	local cached = byTeam[lane]
	if cached == nil or now - cached.at >= 1 or now < cached.at then
		cached = { at = now, allies = CountLaneFrontAllies(lane, laneFrontLocation) }
		byTeam[lane] = cached
	end
	local gameState = getGlobalGameState()
	local aliveUs, aliveThem = gameState.aliveAllyCount or 0, gameState.aliveEnemyCount or 0
	local blocked, why = TempoRules.LaneFrontBlocks(enemies, cached.allies, aliveUs, aliveThem)
	LogLaneFront(team, lane, why, enemies, cached.allies, aliveUs, aliveThem, visible)
	return blocked
end
function getGameState()
	local now = DotaTime()
	if gameStateCache and now - gameStateCache.lastUpdate < stateCacheSeconds then
		return Cache.OwnLaningPhase(gameStateCache, "push")
	end
	local team = GetTeam()
	local enemyTeam = GetOpposingTeam()
	local dotaTime = DotaTime()
	local gameMode = GetGameMode()
	local currentTime = gameMode == 23 and dotaTime * 2 or dotaTime
	gameStateCache = {
		lastUpdate = now,
		currentTime = currentTime,
		gameMode = gameMode,
		team = team,
		enemyTeam = enemyTeam,
		ourAncient = GetAncient(team),
		enemyAncient = GetAncient(enemyTeam),
		aliveAllyCount = Fu.GetNumOfAliveHeroes(false),
		aliveEnemyCount = Fu.GetNumOfAliveHeroes(true),
		aliveAllyCoreCount = Fu.GetAliveCoreCount(false),
		aliveEnemyCoreCount = Fu.GetAliveCoreCount(true),
		teamNetworth = Fu.GetInventoryNetworth(),
		enemyNetworth = select(2, Fu.GetInventoryNetworth()),
		averageLevel = Fu.GetAverageLevel(false),
		hasAegis = Fu.DoesTeamHaveAegis(),
		isEarlyGame = Fu.IsEarlyGame(),
		isMidGame = Fu.IsMidGame(),
		isLateGame = Fu.IsLateGame(),
		isLaningPhase = Fu.IsInLaningPhase(),
	}
	return Cache.OwnLaningPhase(gameStateCache, "push")
end
function getLocationState()
	local now = DotaTime()
	if locationStateCache and now - locationStateCache.lastUpdate < stateCacheSeconds then
		return locationStateCache
	end
	local team = GetTeam()
	locationStateCache = {
		lastUpdate = now,
		laneFronts = {
			[Lane.Top] = GetLaneFrontLocation(team, Lane.Top, 0),
			[Lane.Mid] = GetLaneFrontLocation(team, Lane.Mid, 0),
			[Lane.Bot] = GetLaneFrontLocation(team, Lane.Bot, 0),
		},
		teamFountain = Fu.GetTeamFountain(),
		enemyFountain = Fu.GetTeamFountain(),
		roshanLocation = Fu.GetCurrentRoshanLocation(),
		tormentorLocation = Fu.GetTormentorLocation(team),
		tormentorWaitingLocation = Fu.GetTormentorWaitingLocation(team),
	}
	return locationStateCache
end
function getUnitState()
	local now = DotaTime()
	if unitStateCache and now - unitStateCache.lastUpdate < stateCacheSeconds then
		return unitStateCache
	end
	unitStateCache = {
		lastUpdate = now,
		enemyBuildings = GetUnitList(UnitType.EnemyBuildings),
		alliedHeroes = GetUnitList(UnitType.AlliedHeroes),
		enemyHeroes = arrayFilter(GetUnitList(UnitType.Enemies), function(_, unit)
			return Fu.IsValidHero(unit)
		end),
		alliedCreeps = GetUnitList(UnitType.AlliedCreeps),
		enemyCreeps = arrayFilter(GetUnitList(UnitType.Enemies), function(_, unit)
			return unit:IsCreep() or unit:IsAncientCreep()
		end),
	}
	return unitStateCache
end
-- The gate that returned no push this think, for [SHy-PUSH] push-gate (#12, game 072 10:11-10:38: Winter Wyvern's push
-- of a nearly dead T1 fell to 0 every other think and nobody could tell which rule did it).
local function NoPush(bot, why)
	bot._pushGate = why
	return BotModeDesire.None
end
-- This lane's push group for a bot that is alone (PushRules.AloneGate): other allies within 3000 of the lane front, or
-- in this lane's push mode within 6000 of it (walking in). Returns the group size, how many of them are at the front,
-- and where they stand (their average position: where PushThink walks a joiner).
local JOIN_FRONT_RADIUS = 3000
local JOIN_WALK_IN_RADIUS = 6000
local function LaneGroup(bot, lane, laneFrontLocation)
	local group, atFront, sumX, sumY = 0, 0, 0, 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot and member:IsAlive() and not member:IsIllusion() then
			local dist = GetUnitToLocationDistance(member, laneFrontLocation)
			local front = dist <= JOIN_FRONT_RADIUS
			if front or dist <= JOIN_WALK_IN_RADIUS and member:GetActiveMode() == LANE_PUSH_MODE[lane] then
				group = group + 1
				atFront = atFront + (front and 1 or 0)
				local location = member:GetLocation()
				sumX, sumY = sumX + location.x, sumY + location.y
			end
		end
	end
	if group == 0 then
		return 0, 0, nil
	end
	return group, atFront, Vector(sumX / group, sumY / group, laneFrontLocation.z or 0)
end
function Push.GetPushDesireHelper(bot, lane)
	Push.Step("push.start")
	if bot.laneToPush == nil then
		bot.laneToPush = lane
	end
	maxPushDesire = 0.525
	pushCapSrc = ""
	autoCleanupCache()
	local gameState = getGlobalGameState()
	local locationState = getGlobalLocationState()
	local team = gameState.team
	refreshThreatState(team)
	local killWindow = KillWindow.Tick()
	local killOpen = killWindow.fresh >= 1
		and not killWindow.buyback
		and gameState.aliveAllyCount > gameState.aliveEnemyCount
		and Fu.GetHP(bot) >= 0.3
	local killPush = killOpen and enemyHeroesAtAncient < 1 and not MustStayForBase(bot)
	if killOpen and not killPush then
		KillWindow.LogPushHeld(bot, lane, killWindow, baseThreat.why)
	end
	if killWindow.buyback then
		return NoPush(bot, "buyback")
	end
	local activeMode = bot:GetActiveMode()
	local isAssignedLane = bot:GetAssignedLane() == lane
	enemyAncient = gameState.enemyAncient
	if gameState.isLateGame then
		maxPushDesire = 0.65
	elseif gameState.isMidGame then
		maxPushDesire = 0.575
	end
	-- Advantage window (#12): Aegis with 4+ alive, or enemies dead (PushRules.Advantage). The group push may go up to
	-- its desire; the all-alive cap (0.41) and fewer-than-alive (0.4) are lifted for it below, the own-HP, high-ground
	-- and alone-vs-2 caps stay.
	local adv = ReadAdvantage(gameState, bot)
	-- The one hero sent to a small base threat (Push.SmallThreatRead, game 138 74:02) leaves the push to the others.
	if Push.SmallThreatSent(bot) then
		return NoPush(bot, "small-threat-sent")
	end
	local advDesire = (not gameState.isLaningPhase) and adv.desire or nil
	-- The window's hold drops when the bots left in the push group can't take its target (#405,
	-- Push.WindowHoldTick): the push goes back to its normal desire and caps.
	if advDesire ~= nil and Push.WindowHoldTick(bot, adv) then
		advDesire = nil
	end
	if advDesire ~= nil then
		maxPushDesire = math.max(maxPushDesire, advDesire)
	end
	if gameState.isLaningPhase and not isAssignedLane and Fu.IsCore(bot) then
		return NoPush(bot, "laning-not-assigned")
	end
	if gameState.aliveAllyCount <= gameState.aliveEnemyCount - 2 then
		return NoPush(bot, "outnumbered-alive")
	end
	-- Not in a window kept for defended base creeps (Push.CreepsDefendedNow, #405 game 256): the defender's own ping
	-- for them would stop every pusher for 5s.
	if wasDefendPinged then
		local pings = (Fu.Utils.GameStates or {}).defendPings
		if advDesire ~= nil and Push.CreepsDefendedNow(adv, DotaTime(), pings ~= nil and pings.lane or nil) then
			Push.LogDefendPingSkip(bot, lane, adv)
		else
			return NoPush(bot, "defend-ping")
		end
	end
	-- Base threat still cancels most pushes, but allow finishing a live HG fight.
	if enemyHeroesAtAncient >= 1 then
		local isNearEnemyAncient = enemyAncient and GetUnitToUnitDistance(bot, enemyAncient) < 2500
		local alliesNearby = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
		if not (isNearEnemyAncient and alliesNearby >= 3 and gameState.aliveAllyCount >= gameState.aliveEnemyCount) then
			return NoPush(bot, "base-heroes")
		end
	end
	if laneFrontHasEnemies[lane] then
		return NoPush(bot, "lane-front-enemies")
	end
	if gameState.isLaningPhase then
		do
			local i = 1
			while i <= 5 do
				local teamMember = GetTeamMember(i)
				if teamMember ~= nil and teamMember:GetLevel() < 6 then
					return NoPush(bot, "laning-low-level")
				end
				i = i + 1
			end
		end
	end
	local nearbyAllies = Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
	Push.Step("push.nearby")
	local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600)
	local allyCoreCount = 0
	local enemyCoreCount = 0
	for _, allyHero in ipairs(nearbyAllies) do
		if Fu.IsValidHero(allyHero) and Fu.IsCore(allyHero) then
			allyCoreCount = allyCoreCount + 1
		end
	end
	for _, enemyHero in ipairs(nearbyEnemies) do
		if Fu.IsValidHero(enemyHero) and Fu.IsCore(enemyHero) then
			enemyCoreCount = enemyCoreCount + 1
		end
	end
	if
		#nearbyAllies < #nearbyEnemies and allyCoreCount < enemyCoreCount
		or #nearbyAllies <= 1 and #nearbyEnemies > 0
	then
		return NoPush(bot, "outnumbered-near")
	end
	if activeMode == BotMode.PushTowerTop then
		bot.laneToPush = Lane.Top
	elseif activeMode == BotMode.PushTowerMid then
		bot.laneToPush = Lane.Mid
	elseif activeMode == BotMode.PushTowerBot then
		bot.laneToPush = Lane.Bot
	end
	local alliesNearBot = getCachedAlliesNearLoc(bot:GetLocation(), 1600)
	local enemiesNearBot = getCachedEnemiesNearLoc(bot:GetLocation(), 1600)
	local enemyFountainTpPoint = team == Team.Radiant and direFountainTpPoint or radiantFountainTpPoint
	local laneFrontLocation = GetLaneFrontLocation(team, lane, 0)
	-- All enemies alive (#12, game 067 33:00: `lock-capped why=cap desire=0.41 allies=2 alive=5/5`, 3 of 5 farmed):
	-- ahead (2000+ net worth or 1+ level; a T1/T2 alone no longer, #333), 3-4 bots (closest to the lane front) may
	-- join a group push that is already on this lane (PushRules.FiveAliveCap); the rest keep the 0.41 cap.
	-- Worked out only with every enemy alive and a group already on this lane (per think, per lane: keep it cheap).
	local fiveCap, fiveJoiners, fiveWhy = nil, 5, "off"
	Push.Step("push.five")
	local fiveInputs = { nwLead = 0, levelLead = 0, tier = 0 }
	local laneRank = -1
	if gameState.aliveEnemyCount >= 5 and gameState.aliveAllyCount <= gameState.aliveEnemyCount then
		fiveCap, fiveJoiners, fiveWhy = 0.41, 2, "no-group"
		if lockedPushLane == lane and DotaTime() < (lockedPushLaneUntil or -999) then
			fiveInputs = {
				enemiesAlive = gameState.aliveEnemyCount,
				alliesAlive = gameState.aliveAllyCount,
				nwLead = (gameState.teamNetworth or 0) - (gameState.enemyNetworth or 0),
				levelLead = (gameState.averageLevel or 0) - Fu.GetAverageLevel(true),
				tier = Push.GetLaneBuildingTier(lane),
			}
			fiveCap, fiveJoiners, fiveWhy = PushRules.FiveAliveCap(fiveInputs)
			laneRank = AllyRankTo(bot, laneFrontLocation)
		end
	end
	local fiveJoiner = fiveCap ~= nil and fiveCap > 0.41 and laneRank >= 0 and laneRank < fiveJoiners
	-- Not a bot on a wave claim (#12, game 243 t=1302-1315): it keeps the 0.41 cap (Push.WaveClaimJoinSkip).
	if fiveJoiner and Push.WaveClaimJoinSkip(bot, lane) then
		fiveJoiner = false
	end
	-- No join where the fewer-than-alive cap would cut it (#165, PushRules.JoinBlockedByFewerThanAlive): the lift and
	-- the cap gave one bot 0.70 and 0.40 on either side of 6000 from their Ancient, with farm (0.50) between. A refusal
	-- holds 5 s so a lane front moving around the range does not flip it. Line: join-skip.
	if fiveJoiner and Fu.IsValidBuilding(enemyAncient) then
		local ancientLoc = enemyAncient:GetLocation()
		local open, isAhead = AncientOpenAndAhead(gameState)
		local blocked, group, need = PushRules.JoinBlockedByFewerThanAlive({
			tier = fiveInputs.tier,
			botToAncient = GetUnitToLocationDistance(bot, ancientLoc),
			frontToAncient = getLocationToLocationDistance(laneFrontLocation, ancientLoc),
			joiners = fiveJoiners,
			alliesNear = #alliesNearBot,
			enemiesAlive = gameState.aliveEnemyCount,
			enemiesNear = #enemiesNearBot,
			ancientOpen = open,
			ahead = isAhead,
		})
		bot._pushJoinCapBlockUntil = bot._pushJoinCapBlockUntil or {}
		local skipWhy = nil
		if blocked then
			bot._pushJoinCapBlockUntil[lane] = DotaTime() + PushRules.JOIN_CAP_BLOCK_SECONDS
			skipWhy = "fewer-than-alive"
		elseif DotaTime() < (bot._pushJoinCapBlockUntil[lane] or -999) then
			skipWhy = "held"
		end
		if skipWhy ~= nil then
			fiveJoiner = false
			if DotaTime() >= (bot._pushJoinCapSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._pushJoinCapSkipLogAt = DotaTime() + 8
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s join-skip lane=%s why=%s group=%d need=%d tier=%d bot=%d front=%d alive=%d/%d",
						DotaTime(),
						ShortHeroName(bot),
						tostring(lane),
						skipWhy,
						group,
						need,
						fiveInputs.tier or 0,
						math.floor(GetUnitToLocationDistance(bot, ancientLoc)),
						math.floor(getLocationToLocationDistance(laneFrontLocation, ancientLoc)),
						gameState.aliveAllyCount,
						gameState.aliveEnemyCount
					)
				)
			end
		end
	end
	-- Alone (no ally within 1600, 3+ enemies alive; PushRules.AloneGate): in an advantage window or as a joiner of an
	-- all-alive group push the bot comes to the group as before. Otherwise it walks to this lane's push group when there
	-- is one (2+ allies at the front or walking in, push-gate why=alone-join; PushThink walks it to them) and drops
	-- only when nobody else is on this lane's push. While it walks in, the caps that count allies near the bot count
	-- the group it is joining: fewer-than-alive and hurt-near-ancient the whole group (alliesCounted), the high-ground
	-- cap only the allies already at the front (hgAlliesCounted).
	local alliesCounted, hgAlliesCounted = #alliesNearBot, #alliesNearBot
	bot._pushJoin = bot._pushJoin or {}
	local now = DotaTime()
	local join = bot._pushJoin[lane]
	if join ~= nil and now - (join.seenAt or -999) > 5 then
		join = nil
		bot._pushJoin[lane] = nil
	end
	-- Allies near the bot count as "with" it for this lane only on this lane (#12, game 183 9:41: Crystal Maiden at the
	-- bottom with Wraith King counted as not alone for the top push; PushLaneAlone.LaneAlliesNear).
	local PushLaneAlone = require(GetScriptDirectory() .. "/lib/systems/push_lane_alone_rules")
	local botFrontDist = GetUnitToLocationDistance(bot, laneFrontLocation)
	local laneAlliesNear = #alliesNearBot
	if botFrontDist > PushLaneAlone.NEAR_FRONT and #alliesNearBot > 1 then
		local allyFacts = {}
		for _, ally in ipairs(alliesNearBot) do
			allyFacts[#allyFacts + 1] = {
				self = ally == bot,
				frontDist = GetUnitToLocationDistance(ally, laneFrontLocation),
				onLaneMode = ally:GetActiveMode() == LANE_PUSH_MODE[lane],
			}
		end
		local farLane
		laneAlliesNear, farLane = PushLaneAlone.LaneAlliesNear({ botFrontDist = botFrontDist, allies = allyFacts })
		if farLane and laneAlliesNear <= 1 and now >= (bot._pushFarLaneLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._pushFarLaneLogAt = now + 6
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s push-gate lane=%s why=far-lane dist=%d alliesNear=%d laneAllies=%d",
					now,
					ShortHeroName(bot),
					tostring(lane),
					botFrontDist,
					#alliesNearBot,
					laneAlliesNear
				)
			)
		end
	end
	-- A strength push for a building inside their base (Push.InStrengthPush): its bots gather below the high ground.
	local strengthGroup = advDesire == nil
		and Push.InStrengthPush(bot, lane)
		and getLocationToLocationDistance(laneFrontLocation, enemyFountainTpPoint) < 5000
	if laneAlliesNear <= 1 and gameState.aliveEnemyCount >= 3 then
		local group, atFront, spot = 0, 0, nil
		if #enemiesNearBot == 0 and advDesire == nil and not fiveJoiner then
			group, atFront, spot = LaneGroup(bot, lane, laneFrontLocation)
		end
		join = join or { since = now }
		join.seenAt = now
		local gate, gateWhy = PushRules.AloneGate({
			alliesNear = laneAlliesNear,
			enemiesAlive = gameState.aliveEnemyCount,
			enemiesNear = #enemiesNearBot,
			window = advDesire ~= nil or fiveJoiner,
			group = group,
			joinAge = now - join.since,
		})
		-- The join clock runs only while walking to a group; a timed-out join stays out until the bot is not alone.
		bot._pushJoin[lane] = (gate == "join" or gateWhy == "join-timeout") and join or nil
		-- A strength push's bot with no group to walk to waits at the gather spot (the high-ground gate below). Dropped
		-- here it got the strength push's floor and walked up alone.
		if gate == "drop" and strengthGroup and #enemiesNearBot == 0 then
			gate = "gather"
		end
		if gate == "drop" then
			return NoPush(bot, gateWhy)
		elseif gate == "join" then
			alliesCounted = math.max(alliesCounted, group + 1)
			-- The high-ground cap counts only the group already at the front (not allies still walking in), so a joiner
			-- is never released up their high ground with nobody standing there.
			hgAlliesCounted = math.max(hgAlliesCounted, atFront + 1)
			join.at, join.spot, join.group, join.atFront, join.age = now, spot, group, atFront, now - join.since
		end
	elseif join ~= nil then
		-- Not alone any more: met the group (one line when it had walked to them, near the group's spot).
		bot._pushJoin[lane] = nil
		local spotDist = join.spot ~= nil and GetUnitToLocationDistance(bot, join.spot) or nil
		if
			join.walked
			and PushLaneAlone.Arrived(laneAlliesNear, spotDist)
			and now - join.since <= PushRules.ALONE_JOIN_MAX_SECONDS
			and not Fu.IsMeepoClone(bot)
		then
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s push-join-arrived lane=%s group=%d allies=%d age=%.0f dist=%d",
					now,
					ShortHeroName(bot),
					tostring(lane),
					join.group or 0,
					laneAlliesNear,
					now - join.since,
					spotDist or -1
				)
			)
		end
	end
	if fiveCap ~= nil and advDesire == nil then
		if fiveJoiner then
			maxPushDesire = math.max(maxPushDesire, fiveCap)
		else
			CapPush(0.41, "five")
		end
	end
	local isNearEnemyFountain = getLocationToLocationDistance(laneFrontLocation, enemyFountainTpPoint) < 5000
	-- Their Ancient open and us ahead (#12, game 068 50:33): the fewer-than-alive caps count the enemies seen near.
	Push.Step("push.highGround")
	local ancientOpen, ahead = AncientOpenAndAhead(gameState)
	-- Not when every enemy hero is dead (game 045, 28:18: 3 alive vs 0, push capped at 0.15, Dire left for Roshan).
	-- In a window from enemy deaths, 2 allies at the high ground are enough (an Aegis window still needs 3).
	-- A bot of an allowed group push gathers below their high ground instead of being cut to 0.15 (PushRules.HgGather,
	-- game 068 52:33-54:00): an advantage window, or a joiner of an all-alive push whose group the fewer-than-alive cap
	-- would let up (their Ancient open and us ahead).
	-- A kept window (Push.AdvantageKeep: 2+ more of ours alive, at their open Ancient) counts as such a window.
	-- A long window (at most one of theirs alive, 40s+ to the first respawn) needs one (PushRules.HgGatherNeed, #324 live
	-- game 7132d75: `hg-gather lane=2 need=2 atSpot=0 allies=1` held Templar Assassin below Radiant's mid high ground).
	local hgAllies = PushRules.HgGatherNeed({
		window = advDesire ~= nil,
		dead = adv ~= nil and adv.dead or nil,
		why = adv ~= nil and adv.why or nil,
		enemiesAlive = gameState.aliveEnemyCount,
		firstLeft = adv ~= nil and adv.minLeft or nil,
	})
	local hgMode = "none"
	local hgReadyRead = nil
	-- Four or five of theirs living: their towers and the net worth decide whether an ordinary push goes up (hg_many.lua,
	-- #405). A strength push asks for itself; a push window (dead enemies, the Aegis) is not asked.
	local manyHold = isNearEnemyFountain
		and advDesire == nil
		and not strengthGroup
		and not HgMany.Allows(team, lane, "gate")
	if manyHold then
		hgMode = "hold"
		CapPush(0.15, "hg-many")
		Push.NoteHgManyHold(team, lane)
	elseif isNearEnemyFountain and gameState.aliveEnemyCount > 0 then
		hgMode = ReadHgGather(bot, lane, {
			team = team,
			enemyFountain = enemyFountainTpPoint,
			enemiesAlive = gameState.aliveEnemyCount,
			alliesAlive = gameState.aliveAllyCount,
			alliesNear = hgAlliesCounted,
			need = hgAllies,
			groupAllowed = advDesire ~= nil
				or strengthGroup
				or fiveJoiner
					and hgAllies >= PushRules.FewerThanAliveCount(
						ancientOpen,
						ahead,
						gameState.aliveEnemyCount,
						#enemiesNearBot
					),
			why = advDesire ~= nil and ("adv:" .. tostring(adv.why))
				or strengthGroup and "strength"
				or ("join:" .. fiveWhy),
		})
		if hgMode == "cap" then
			CapPush(0.15, "hg")
			-- The strength push's floor stays off while the gate refuses this lane (StrengthPush.LaneDesire).
			bot._hgCap = bot._hgCap or {}
			bot._hgCap[lane] = DotaTime()
		end
		-- The ordinary push (no advantage window) goes up only with a ready group at the front (Push.HgReadyRead, game
		-- 122 second task: Dire went on at Radiant's mid T3 and chased into the base while Huskar fell under 0.3);
		-- else the push is capped as for "cap" and the bots farm or back off below their high ground. Not once both of
		-- their T4s are down (Q49 of 2026-12-29, Push.LogHgReadySkip): their Ancient is open.
		if hgMode == "go" and advDesire == nil and ancientOpen then
			Push.LogHgReadySkip(bot, lane)
		elseif hgMode == "go" and advDesire == nil then
			hgReadyRead = Push.HgReadyRead(bot, lane, laneFrontLocation)
			if not hgReadyRead.ok then
				hgMode = "hold"
				CapPush(0.15, "hg-not-ready")
			end
		end
	end
	-- The high ground may be taken on this lane: the strength push's hold clock starts (game 104 fix 6).
	if isNearEnemyFountain and hgMode ~= "cap" and hgMode ~= "gather" and hgMode ~= "hold" then
		Push.NoteStrengthHgGo(lane)
	end
	-- With every enemy dead (wipe) the own-HP cap starts at 30% (game 067 t=1376: `lock-capped why=cap desire=0.25
	-- alive=4/0` held the push of a bot at 30-50% HP while nobody could defend). In an advantage window (dead enemies
	-- or the Aegis) with no enemy hero near: 40%; the Aegis holder 30%; a capped bot lets go 5% higher
	-- (PushRules.OwnHpCap, game 068 2331-2376, game 069 1543-1640).
	-- The Aegis holder in a window is not capped at all (PushRules.OwnHpCap aegisStay, game 103 35:12-35:23); line:
	-- aegis-stay why=own-hp where the holder's old 30% floor would have capped it.
	local wipeWindow = advDesire ~= nil and gameState.aliveEnemyCount == 0
	local aegisStay = advDesire ~= nil and Fu.IsHaveAegis(bot)
	local ownHpCapped = Fu.GetHP(bot)
		< (
			not aegisStay and Push.HealTripHeldFloor(bot, wipeWindow, advDesire ~= nil)
			or PushRules.OwnHpCap({
				wipe = wipeWindow,
				window = advDesire ~= nil,
				aegisHolder = aegisStay,
				aegisStay = aegisStay,
				enemiesNear = #enemiesNearBot,
				wasCapped = bot._ownHpCapped == true,
			})
		)
	if aegisStay and Fu.GetHP(bot) < PushRules.OwnHpCapBelow(true) then
		Push.LogAegisStay(bot, "own-hp")
	end
	bot._ownHpCapped = ownHpCapped
	-- Not in a dead-enemy window the retreat stays out of (#324, game 099 t=2177-2198: `lock-capped src=own-hp` held
	-- Earth Spirit, Lina and Dark Willow at 0.25 with four Dire heroes dead; WindowStay "stay": 20%+ HP, no enemy near,
	-- no tower or creep fire).
	if ownHpCapped and require(GetScriptDirectory() .. "/lib/systems/window_stay").ForBot(bot) ~= "stay" then
		CapPush(0.25, "own-hp")
	end
	Push.Step("push.gates")
	if Fu.IsDoingRoshan(bot) and #Fu.GetAlliesNearLoc(locationState.roshanLocation, 2800) >= 3 then
		return NoPush(bot, "roshan")
	end
	local ourAncient = gameState.ourAncient
	if Fu.IsValidBuilding(ourAncient) and Push.IsHealthyInsideFountain(bot) then
		local enemiesNearAncient = Fu.GetEnemiesNearLoc(ourAncient:GetLocation(), 1000)
		if
			gameState.aliveAllyCount >= #enemiesNearAncient
			and gameState.aliveAllyCoreCount >= gameState.aliveEnemyCoreCount
		then
			return 0.6
		end
	end
	if
		enemyAncient
		and GetUnitToUnitDistance(bot, enemyAncient) < 1000
		and Fu.CanBeAttacked(enemyAncient)
		and Fu.GetHP(bot) > 0.4
		and not Push.HasBackdoorProtect(enemyAncient)
	then
		bot:SetTarget(enemyAncient)
		bot:Action_AttackUnit(enemyAncient, true)
		return 0.6
	end
	-- Game 037 (30:34 and 33:36, 3-0 each): with all five Dire alive and Dire ahead, the lock capped
	-- push to 0.40 at the Dire bottom T2 and the bots stayed there (capped push was still their top
	-- mode) until Dire came. Behind (enemy net worth 2000+ higher, or our average level 1+ lower) with
	-- every enemy alive and the lane's next target a T2 or deeper: no push on that lane. An Aegis push
	-- still goes. The per-lane flag (GameStates.enemyHalfOff[lane]) also walks farm off the enemy half
	-- on that lane for 20s (mode_farm_generic).
	do
		local enemyPlayers = #GetTeamPlayers(GetOpposingTeam())
		local allEnemiesAlive = enemyPlayers > 0 and gameState.aliveEnemyCount >= enemyPlayers
		local behindNetworth = (gameState.enemyNetworth or 0) > (gameState.teamNetworth or 0) + 2000
		local behindLevel = Fu.GetAverageLevel(true) >= (gameState.averageLevel or 0) + 1
		local tier = Push.GetLaneBuildingTier(lane)
		if
			allEnemiesAlive
			and gameState.aliveEnemyCount >= gameState.aliveAllyCount
			and (behindNetworth or behindLevel)
			and tier >= 2
			and not (gameState.hasAegis and gameState.aliveAllyCount >= 4)
			and not gameState.isLaningPhase
		then
			Fu.Utils.GameStates = Fu.Utils.GameStates or {}
			Fu.Utils.GameStates.enemyHalfOff = Fu.Utils.GameStates.enemyHalfOff or {}
			Fu.Utils.GameStates.enemyHalfOff[lane] = DotaTime() + 20
			if DotaTime() >= (bot._pushBehindLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._pushBehindLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s behind-stop lane=%s tier=%d alive=%d/%d nw=%d/%d lvl=%.1f/%.1f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(lane),
						tier,
						gameState.aliveAllyCount,
						gameState.aliveEnemyCount,
						math.floor(gameState.teamNetworth or 0),
						math.floor(gameState.enemyNetworth or 0),
						gameState.averageLevel or 0,
						Fu.GetAverageLevel(true)
					)
				)
			end
			return NoPush(bot, "behind-stop")
		end
	end
	local attackTarget = bot:GetAttackTarget()
	-- Wait for creeps instead of fully dropping push when backdoor protection is up.
	-- Not in a wipe. Not for the Glyph (#12, game 074): it ends in 7s and the group waits it out at the tower
	-- (GlyphWaitThink), so the push is not capped for it.
	if Fu.IsValidBuilding(attackTarget) and Push.HasBackdoorOnly(attackTarget) and not wipeWindow then
		CapPush(0.25, "backdoor")
	end
	local anyLaneBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Top)
		or not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Mid)
		or not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Bot)
	local isSiegingAncient = false
	if anyLaneBarracksDown and enemyAncient then
		local distanceToAncient = GetUnitToUnitDistance(bot, enemyAncient)
		local alliesNearAncient = Fu.GetAlliesNearLoc(enemyAncient:GetLocation(), 3000)
		if distanceToAncient < 3000 and #alliesNearAncient >= 2 then
			isSiegingAncient = true
		end
	end
	Push.Step("push.team")
	local aliveAllyCount = gameState.aliveAllyCount
	local aliveEnemyCount = gameState.aliveEnemyCount
	if teamPushLane == nil then
		-- Out of a window, the team's fresh lane switch is the team's lane until its T3 falls or KEEP_SECONDS pass
		-- (Push.LaneSwitchTeamLane; headless game 291 t=2566: the lane-front pick left the switch's lane at age 20).
		teamPushLane = advDesire == nil and Push.LaneSwitchTeamLane() or nil
		if teamPushLane ~= nil then
			Push.LogTeamLaneFollow(teamPushLane)
		else
			teamPushLane = advDesire ~= nil and WindowLane(bot, lane, adv) or Push.WhichLaneToPush(bot, lane)
		end
	end
	-- A team lane the hg-many hold caps does not gate this lane (Push.HgManyFreesLane, headless game 307 t=3066).
	local isTeamPushLane = teamPushLane == lane
		or advDesire == nil and teamPushLane ~= nil and Push.HgManyFreesLane(team, teamPushLane, lane, "team")
	local hasHumanEnemy = Fu.Utils.IsHumanPlayerInTeam(GetOpposingTeam())
	if hasHumanEnemy then
		-- The lane's building has to exist, not be seen or attackable (#12, game 087: Fu.IsValidBuilding rejects a
		-- tower in fog, under the Glyph or still protected, and dropped Radiant's 0.90 pushes at 708-870 while the
		-- towers stood; the Glyph has its own wait, GlyphWaitThink). A lane-done push uses that building when this
		-- lane's own target is gone (game 092 t=2615). For 2s after a building on the lane falls, the empty target
		-- does not drop the push (game 092 t=713, the second the top T1 fell).
		local laneTarget = getLaneTargetBuilding(lane)
		local function targetAlive(unit)
			return unit ~= nil and not unit:IsNull() and unit:IsAlive()
		end
		local whyHold = nil
		local episode = bot._laneDoneEpisode
		if not targetAlive(laneTarget) and episode ~= nil and episode.lane == lane and targetAlive(episode.target) then
			laneTarget = episode.target
			whyHold = "lane-done"
		end
		bot._laneFellGrace = bot._laneFellGrace or {}
		bot._laneTargetWas = bot._laneTargetWas or {}
		if not targetAlive(laneTarget) then
			local nowLane = DotaTime()
			if bot._laneTargetWas[lane] and bot._laneFellGrace[lane] == nil then
				bot._laneFellGrace[lane] = nowLane + 2
				whyHold = "fell"
			end
			bot._laneTargetWas[lane] = nil
			if bot._laneFellGrace[lane] == nil or nowLane > bot._laneFellGrace[lane] then
				return NoPush(bot, "no-lane-target")
			end
			whyHold = whyHold or "fell"
		else
			bot._laneTargetWas[lane] = true
			bot._laneFellGrace[lane] = nil
		end
		if whyHold ~= nil and not Fu.IsMeepoClone(bot) then
			bot._laneHoldLogAt = bot._laneHoldLogAt or {}
			if DotaTime() >= (bot._laneHoldLogAt[whyHold] or -999) then
				bot._laneHoldLogAt[whyHold] = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s no-lane-hold why=%s lane=%s",
						DotaTime(),
						ShortHeroName(bot),
						whyHold,
						tostring(lane)
					)
				)
			end
		end
	else
		local distanceToEnemyFountain = getLocationToLocationDistance(bot:GetLocation(), enemyFountainTpPoint)
		local isBotNearEnemyFountain = distanceToEnemyFountain < 5000
		local botLaneToPush = bot.laneToPush
		local isLaneBarracksAlive = Fu.Utils.IsAnyBarracksOnLaneAlive(false, lane)
		if isBotNearEnemyFountain and lane == botLaneToPush and isLaneBarracksAlive then
		elseif not isTeamPushLane then
			return NoPush(bot, "not-team-lane")
		end
	end
	local pushingTeammates = 0
	local teamPlayers = GetTeamPlayers(gameState.team)
	do
		local i = 1
		while i <= #teamPlayers do
			local teamMember = GetTeamMember(i)
			if teamMember ~= nil and teamMember:IsAlive() and teamMember ~= bot then
				local memberMode = teamMember:GetActiveMode()
				local isMemberPushing = memberMode == BotMode.PushTowerTop
					or memberMode == BotMode.PushTowerMid
					or memberMode == BotMode.PushTowerBot
				local isMemberAtFront = GetUnitToLocationDistance(teamMember, laneFrontLocation) < 2500
				if isMemberPushing or isMemberAtFront then
					pushingTeammates = pushingTeammates + 1
				end
			end
			i = i + 1
		end
	end
	-- The cohesion boosts below (lane lock, push floors, supports following a lane, push after a defend) were off in any
	-- game with a human on either team, which also took them from the bots next to the human (#303). Now they apply to
	-- every team that has bots (TeamGroup.CohesionBoosts); one line per team says so.
	if cohesionBoosts == nil then
		local botCount = 0
		for _, playerId in ipairs(GetTeamPlayers(GetTeam())) do
			if IsPlayerBot(playerId) then
				botCount = botCount + 1
			end
		end
		cohesionBoosts = Fu.TeamGroup.CohesionBoosts(botCount)
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f cohesion-boosts team=%s on=%s bots=%d human_on_team=%s human_on_other=%s",
				DotaTime(),
				GetTeam() == Team.Radiant and "radiant" or "dire",
				tostring(cohesionBoosts),
				botCount,
				tostring(Fu.Utils.IsHumanPlayerInTeam(GetTeam())),
				tostring(Fu.Utils.IsHumanPlayerInTeam(GetOpposingTeam()))
			)
		)
	end
	-- Finish a tower the group can kill (#12, game 047 ~18:00: Radiant went back and forth under Dire's bottom T2 while
	-- it was nearly dead, the backdoor and low-HP caps holding push at 0.25). Under 25% HP, or the damage of the allies
	-- near it over 5s beats its HP, with 2+ allies there: push at 0.9 whatever the caps.
	local function FinishTower()
		local tower = (bot:GetNearbyTowers(1200, true) or {})[1]
		if not Fu.IsValidBuilding(tower) or not tower:IsAlive() then
			return false
		end
		-- Blocked for a few seconds after this bot's finish on this tower dropped for enemies or low HP (#12, game 101
		-- t=953-955: Earth Spirit `finish-drop why=enemies hp=0.31`, then finish-tower again 2s later and a drop at
		-- hp 0.13). Line: finish-block (once per block).
		local block = bot._finishBlock
		if block ~= nil and block.tower == tower and DotaTime() < block.untilAt then
			if not block.logged and not Fu.IsMeepoClone(bot) then
				block.logged = true
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s finish-block why=%s lane=%s left=%.1f towerHp=%d hp=%.2f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(block.why),
						tostring(lane),
						block.untilAt - DotaTime(),
						tower:GetHealth(),
						Fu.GetHP(bot)
					)
				)
			end
			return false
		end
		-- Not a tower the window keeps the push off (#12, game 103 41:41-41:54: `fort-window-skip` named tower3_mid, then
		-- all five ran finish-tower on it at 948 HP while the Ancient was the window's target). In a fort window: only a
		-- tower Push.FortWindowAllowsUnit lets through (backdoor or one covering the walk); in a T4 window on this lane:
		-- only a T4. Line: finish-tower-skip why=fort-window|t4-window (Push.LogFinishTowerSkip).
		local fortWindow = Push.WindowFort()
		if fortWindow ~= nil and not Push.FortWindowAllowsUnit(bot, fortWindow, tower, Push.FortOpen(fortWindow)) then
			Push.LogFinishTowerSkip(bot, lane, tower, "fort-window")
			return false
		end
		if Push.WindowT4(lane) ~= nil and not Push.T4WindowAllowsUnit(tower) then
			Push.LogFinishTowerSkip(bot, lane, tower, "t4-window")
			return false
		end
		local frontDist = getLocationToLocationDistance(GetLaneFrontLocation(team, lane, 0), tower:GetLocation())
		-- A low tower in reach on this lane is not refused for the lane front (Push.FinishFrontLowInReach and
		-- PushRules.FinishLaneFrontRefuses, #87 item 149, game 242 t=791-796); its hold may then be finished alone.
		local lowInReach, sameLane = Push.FinishFrontLowInReach(bot, tower, lane, frontDist)
		-- A save Glyph kills our wave at the tower and the lane front jumps back (game 073 t=1492-1496: front=6392, all
		-- five walked 5000-6500 away from Dire's top T2 at 655 HP). While the tower has the Glyph and no backdoor
		-- protection, the group at it still counts (the hold waits the Glyph out).
		local glyphOnly = tower:HasModifier("modifier_fountain_glyph") and not Push.HasBackdoorOnly(tower)
		-- An advantage window on this lane is not refused for the lane front: its damage decides (#324, game 110 t=1625
		-- `finish-tower-check hp=805 why=lane-front front=7600` with 29s of the window left; PushRules.FinishArmDamage).
		local windowOnLane, windowLeft = Push.AdvantageWindowOnLane(lane)
		if not windowOnLane then
			windowLeft = nil
		end
		if frontDist >= 2500 and not glyphOnly and windowLeft == nil then
			if
				tower:GetHealth() / math.max(1, tower:GetMaxHealth()) < 0.5
				and DotaTime() >= ((bot._finishTowerCheckAt or {})[lane] or -999)
				and not sameLane
			then
				bot._finishTowerCheckAt = bot._finishTowerCheckAt or {}
				bot._finishTowerCheckAt[lane] = DotaTime() + 15
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s finish-tower-check hp=%d why=lane-front front=%d lane=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tower:GetHealth(),
						math.floor(frontDist),
						tostring(lane)
					)
				)
			end
			if
				PushRules.FinishLaneFrontRefuses({
					frontDist = frontDist,
					glyphOnly = glyphOnly,
					lowInReach = lowInReach,
					sameLane = sameLane,
				})
			then
				return false
			end
		end
		do
			local towerAllies, damage5s, hitting = Push.TowerHitters(tower)
			local towerHp = tower:GetHealth()
			-- Above 25% HP the measured loss must beat its HP too (PushRules.FinishArmDamage, game 107 fix A.1).
			local real5s = Push.TowerRealDamage5s(tower)
			-- In a window: the measured loss, or the last one read before a Glyph (Push.TowerRealDamageRecent).
			local windowReal5s = nil
			if windowLeft ~= nil then
				windowReal5s = real5s
				if (windowReal5s or 0) <= 0 then
					windowReal5s = Push.TowerRealDamageRecent(tower, Push.FINISH_WINDOW_REAL_AGE)
				end
			end
			local armOk, armWhy = PushRules.FinishArmDamage({
				hpRatio = towerHp / math.max(1, tower:GetMaxHealth()),
				towerHp = towerHp,
				estimate5s = damage5s,
				real5s = real5s,
				windowLeft = windowLeft,
				windowReal5s = windowReal5s,
			})
			local finish = towerAllies >= 2 and armOk
			-- The estimate said yes and the measured loss said no (5s per bot and lane).
			-- Line: [SHy-PUSH] finish-tower-check why=real-slow hp= dmg5s= real= hitting= allies= lane=.
			if
				not finish
				and towerAllies >= 2
				and armWhy == "real-slow"
				and DotaTime() >= ((bot._finishRealCheckAt or {})[lane] or -999)
				and not Fu.IsMeepoClone(bot)
			then
				bot._finishRealCheckAt = bot._finishRealCheckAt or {}
				bot._finishRealCheckAt[lane] = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s finish-tower-check why=real-slow hp=%d dmg5s=%d real=%d hitting=%d allies=%d lane=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						towerHp,
						math.floor(damage5s),
						math.floor(real5s or 0),
						hitting,
						towerAllies,
						tostring(lane)
					)
				)
			end
			-- Not a tier 3+ tower with every enemy alive and about as many coming (game 106 fix A.3).
			if finish and Push.FinishHgBlocked(bot, lane, tower, towerAllies) then
				return false
			end
			-- Diagnostic: a hurt tower near the group, whether the rule fires (game 048: it never did).
			if not finish and towerHp / math.max(1, tower:GetMaxHealth()) < 0.5 then
				if DotaTime() >= ((bot._finishTowerCheckAt or {})[lane] or -999) then
					bot._finishTowerCheckAt = bot._finishTowerCheckAt or {}
					bot._finishTowerCheckAt[lane] = DotaTime() + 15
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s finish-tower-check hp=%d dmg5s=%d allies=%d lane=%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							towerHp,
							math.floor(damage5s),
							towerAllies,
							tostring(lane)
						)
					)
				end
			end
			if finish then
				-- Read by the Roshan yield in Push.GetPushDesire: a tower about to fall goes first.
				bot._finishTowerAt = DotaTime()
				-- The finish hold (FinishHoldDesire) keeps this push through the other gates until the tower falls.
				local hold = bot._finishHold
				if hold == nil or hold.tower ~= tower or hold.lane ~= lane then
					-- Past the lane-front gate as a low tower in reach (#87 item 149): the same hold Push.FinishExemptArm
					-- arms, which one bot may finish while no enemy hero is near.
					bot._finishHold = { lane = lane, tower = tower, start = DotaTime(), lowInReach = sameLane or nil }
				end
				if DotaTime() >= (bot._finishTowerLogAt or -999) then
					bot._finishTowerLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s finish-tower hp=%d dmg5s=%d allies=%d lane=%s real=%s hitting=%d arm=%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							towerHp,
							math.floor(damage5s),
							towerAllies,
							tostring(lane),
							real5s ~= nil and tostring(math.floor(real5s)) or "-",
							hitting,
							tostring(armWhy)
						)
					)
				end
				return true
			end
		end
		return false
	end
	if cohesionBoosts and not gameState.isLaningPhase and not gameState.isEarlyGame then
		if pushingTeammates >= 2 and lane == teamPushLane then
			local laneFront = GetLaneFrontLocation(team, lane, 0)
			local ourFountainTpPoint = team == Team.Radiant and radiantFountainTpPoint or direFountainTpPoint
			local distanceToOurFountain = getLocationToLocationDistance(laneFront, ourFountainTpPoint)
			local distanceToEnemyFountain = getLocationToLocationDistance(laneFront, enemyFountainTpPoint)
			if distanceToEnemyFountain < distanceToOurFountain then
				lockedPushLane = lane
				lockedPushLaneUntil = DotaTime() + 8
			end
		end
		-- A lock on another lane does not gate the fresh switch's lane while it is the team's (Push.LockFollowSwitch).
		if lockedPushLane ~= nil and Push.LockFollowSwitch(bot, lockedPushLane, teamPushLane) then
			lockedPushLane = nil
		end
		-- Nor a lock on a lane the hg-many hold caps (Push.HgManyFreesLane, headless game 307 t=3066).
		if
			lockedPushLane ~= nil
			and lockedPushLane ~= lane
			and advDesire == nil
			and Push.HgManyFreesLane(team, lockedPushLane, lane, "lock")
		then
			lockedPushLane = nil
		end
		if lockedPushLane ~= nil and DotaTime() < lockedPushLaneUntil then
			if lane == lockedPushLane then
				-- Game 036 (23:25, 30:01, 35:11): this lock returned before every later safety cap, so
				-- four bots stayed on the Dire high ground with all 5 Dire alive and got wiped. The
				-- caps now apply inside the lock: maxPushDesire already holds the HG / own-HP / 5-alive caps.
				local lockDesire = math.max(0.55, RemapValClamped(GetPushLaneDesire(lane), 0, 1, 0, maxPushDesire))
				-- Advantage window / a joiner of an all-alive push (#12): raised to the group's desire, then the caps' order
				-- (PushRules.LockDesire, tested in tests/test_push_rules.lua). A wipe (no enemy alive) skips group-hurt; the
				-- advantage window skips fewer-than-alive.
				local groupHurt = false
				if isNearEnemyFountain and #alliesNearBot >= 2 then
					local hurtCount, hpSum = 0, 0
					for _, allyHero in ipairs(alliesNearBot) do
						if Fu.IsValidHero(allyHero) then
							local allyHp = Fu.GetHP(allyHero)
							hpSum = hpSum + allyHp
							if allyHp < 0.4 then
								hurtCount = hurtCount + 1
							end
						end
					end
					groupHurt = hurtCount >= 2 and hpSum / #alliesNearBot < 0.6
				end
				local capReason, raisedWhy
				lockDesire, capReason, raisedWhy = PushRules.LockDesire({
					base = lockDesire,
					advantage = advDesire,
					joinCap = fiveJoiner and fiveCap or nil,
					maxPush = maxPushDesire,
					alliesNear = alliesCounted,
					enemiesNear = #enemiesNearBot,
					enemiesAlive = gameState.aliveEnemyCount,
					tier = Push.GetLaneBuildingTier(lane),
					nearAncient = enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) < 6000,
					groupHurt = groupHurt,
					gathering = hgMode == "gather",
					ancientOpen = ancientOpen,
					ahead = ahead,
				})
				if raisedWhy == "advantage" then
					raisedWhy = "advantage:" .. tostring(adv.why)
				elseif raisedWhy == "join" then
					raisedWhy = "join:" .. fiveWhy
				end
				if capReason ~= nil and DotaTime() >= (bot._pushLockCapLogAt or -999) and not Fu.IsMeepoClone(bot) then
					bot._pushLockCapLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s lock-capped lane=%s why=%s desire=%.2f allies=%d enemies=%d alive=%d/%d hg=%s five=%s cap=%s joiners=%d rank=%d nwLead=%d lvlLead=%.1f tier=%d adv=%s hp=%.2f src=%s hgMode=%s%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							tostring(lane),
							capReason,
							lockDesire,
							#alliesNearBot,
							#enemiesNearBot,
							gameState.aliveAllyCount,
							gameState.aliveEnemyCount,
							tostring(isNearEnemyFountain),
							fiveWhy,
							fiveCap ~= nil and string.format("%.2f", fiveCap) or "-",
							fiveJoiners,
							laneRank,
							math.floor(fiveInputs.nwLead),
							fiveInputs.levelLead,
							fiveInputs.tier,
							advDesire ~= nil and tostring(adv.why) or "-",
							Fu.GetHP(bot),
							pushCapSrc == "" and "-" or pushCapSrc,
							hgMode,
							-- The readiness of the group going up (Push.HgReadyRead), when it was read.
							hgReadyRead ~= nil
									and string.format(
										" avgHp=%.2f minHp=%.2f far=%d n=%d",
										hgReadyRead.avgHp,
										hgReadyRead.minHp,
										hgReadyRead.far,
										hgReadyRead.n
									)
								or ""
						)
					)
				end
				if FinishTower() then
					return math.max(lockDesire, 0.9)
				end
				if raisedWhy ~= nil and capReason == nil then
					bot._pushRaisedAt, bot._pushRaisedWhy = DotaTime(), raisedWhy
					-- The group-join this bot was asked into, read by the window-end walk (game 186 fix).
					if advDesire == nil then
						bot._groupJoinSeen = { at = DotaTime(), joiners = fiveJoiners, lane = lane }
					end
					if advDesire ~= nil then
						LogAdvantagePush(bot, lane, adv, lockDesire, #alliesNearBot, gameState)
					else
						LogGroupJoin(bot, lane, fiveWhy, lockDesire, laneRank, fiveJoiners, fiveInputs)
					end
				end
				return lockDesire
			else
				return NoPush(bot, "lock-other-lane")
			end
		else
			lockedPushLane = nil
		end
	end
	Push.Step("push.lane")
	local laneDesire = RemapValClamped(GetPushLaneDesire(lane), 0, 1, 0, maxPushDesire)
	local botLevel = bot:GetLevel()
	local hpRatio = Fu.GetHP(bot)
	local allyCoreCount = gameState.aliveAllyCoreCount
	local enemyCoreCount = gameState.aliveEnemyCoreCount
	local canPush = aliveEnemyCount == 0
		or allyCoreCount >= enemyCoreCount
		or allyCoreCount >= 1 and aliveAllyCount >= aliveEnemyCount + 2
		or enemyAncient and GetUnitToUnitDistance(bot, enemyAncient) < 3500 and #alliesNearBot >= #enemiesNearBot
	if not canPush then
		return NoPush(bot, "cannot-push")
	end
	if not gameState.isEarlyGame then
		if gameState.hasAegis and aliveAllyCount >= 4 then
			laneDesire = laneDesire + 0.25
			-- Not over a cap that already applied (#12, games 082-085: `advantage-push why=aegis desire=0.60` from Puck at
			-- 12-32% HP with allies=1: this lift undid the own-HP and high-ground caps; which cap held the healthy ones with
			-- allies=3 at 0.60, e.g. Largo at the mid T3 in game 082 t=1091, is unverified: aegis-lift-skip names it).
			if pushCapSrc == "" then
				maxPushDesire = math.max(maxPushDesire, 0.6)
			elseif DotaTime() >= (bot._aegisLiftSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._aegisLiftSkipLogAt = DotaTime() + 8
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s aegis-lift-skip lane=%s src=%s max=%.2f hp=%.2f allies=%d enemies=%d",
						DotaTime(),
						ShortHeroName(bot),
						tostring(lane),
						pushCapSrc,
						maxPushDesire,
						Fu.GetHP(bot),
						#alliesNearBot,
						#enemiesNearBot
					)
				)
			end
		end
		if aliveAllyCount >= aliveEnemyCount and gameState.averageLevel >= 12 then
			local networthLead = gameState.teamNetworth - gameState.enemyNetworth
			laneDesire = laneDesire + RemapValClamped(networthLead, 5000, 10000, 0, 0.5)
		end
	end
	Push.Step("push.ready")
	local isReadyToPush = botLevel >= 6
		and (
			not gameState.isLaningPhase
			or aliveAllyCount >= aliveEnemyCount + 2
			or aliveEnemyCount <= 2 and aliveAllyCount >= 4
		)
	if enemyHeroesOnHighGround >= 2 and DotaTime() - recentDefendTime < 10 then
		return NoPush(bot, "hg-defend")
	end
	-- Not while gathering below their high ground; with their Ancient open and us ahead, against the enemies seen near
	-- (PushRules.FewerThanAliveCount, game 068 50:33).
	if enemyAncient and Push.GetLaneBuildingTier(lane) >= 2 and hgMode ~= "gather" then
		local distanceToEnemyAncient = GetUnitToUnitDistance(bot, enemyAncient)
		local enemyCount = PushRules.FewerThanAliveCount(ancientOpen, ahead, aliveEnemyCount, #enemiesNearBot)
		if
			distanceToEnemyAncient < 6000
			and alliesCounted + 1 < enemyCount
			and hpRatio < 0.65
			and not (killPush and #alliesNearBot >= 2 and #enemiesNearBot < #alliesNearBot)
		then
			return NoPush(bot, "hurt-near-ancient")
		elseif distanceToEnemyAncient < 6000 and alliesCounted < enemyCount and advDesire == nil then
			CapPush(0.4, "fewer-than-alive")
		end
	end
	local pushDesire = math.min(math.max(laneDesire, 0), maxPushDesire)
	-- Advantage window (#12): the team's push lane goes at the window's desire, under the caps still in maxPushDesire
	-- (own HP, high ground, backdoor); alone-vs-2 below still holds.
	if advDesire ~= nil and (teamPushLane == nil or teamPushLane == lane) and pushDesire < advDesire then
		local raised = math.min(advDesire, maxPushDesire)
		if raised > pushDesire then
			pushDesire = raised
			if raised >= 0.5 then
				bot._pushRaisedAt, bot._pushRaisedWhy = DotaTime(), "advantage:" .. tostring(adv.why)
				LogAdvantagePush(bot, lane, adv, raised, #alliesNearBot, gameState)
			end
		end
	end
	local earlyGameEnd = gameState.gameMode == 23 and 12 * 60 or 15 * 60
	if DotaTime() < earlyGameEnd then
		local laneTier = Push.GetLaneBuildingTier(lane)
		if laneTier >= 3 then
			local deadEnemyCount = 5 - aliveEnemyCount
			if deadEnemyCount < 2 then
				local otherLanes = lane == Lane.Top and { Lane.Mid, Lane.Bot }
					or (lane == Lane.Mid and { Lane.Top, Lane.Bot } or { Lane.Top, Lane.Mid })
				local anyOtherLaneOpen = arraySome(otherLanes, function(_, otherLane)
					return Push.GetLaneBuildingTier(otherLane) <= 2
				end)
				if anyOtherLaneOpen then
					pushDesire = math.min(pushDesire, 0.1)
				end
			end
		end
	end
	if #alliesNearBot <= 1 and #enemiesNearBot >= 2 then
		pushDesire = math.min(pushDesire, 0.2)
	end
	-- Wipe push (#12): with no enemy hero alive, a bot above 30% HP near this lane's front pushes it above Roshan
	-- and the walk home.
	if
		aliveEnemyCount == 0
		and Fu.GetHP(bot) >= 0.3
		and getLocationToLocationDistance(GetLaneFrontLocation(team, lane, 0), bot:GetLocation()) < 4000
	then
		pushDesire = math.max(pushDesire, 0.9)
		if DotaTime() >= (bot._wipePushLogAt or -999) then
			bot._wipePushLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s wipe-push lane=%s alive=%d/0 hp=%.2f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(lane),
					gameState.aliveAllyCount,
					Fu.GetHP(bot)
				)
			)
		end
	end
	if FinishTower() then
		pushDesire = math.max(pushDesire, 0.9)
	end
	Push.Step("push.group")
	local groupHurt = false
	if isNearEnemyFountain and #alliesNearBot >= 2 then
		local hurtCount = 0
		local hpSum = 0
		for _, allyHero in ipairs(alliesNearBot) do
			if Fu.IsValidHero(allyHero) then
				local allyHp = Fu.GetHP(allyHero)
				hpSum = hpSum + allyHp
				if allyHp < 0.4 then
					hurtCount = hurtCount + 1
				end
			end
		end
		local averageHp = #alliesNearBot > 0 and hpSum / #alliesNearBot or 1
		if hurtCount >= 2 and averageHp < 0.6 and aliveEnemyCount > 0 and aliveEnemyCount >= #alliesNearBot - 2 then
			pushDesire = math.min(pushDesire, 0.15)
			groupHurt = true
		end
	end
	if cohesionBoosts then
		if not gameState.isLaningPhase then
			pushDesire = math.max(pushDesire, 0.02)
		end
		if isReadyToPush and hpRatio > 0.4 and not gameState.isEarlyGame then
			if aliveEnemyCount <= 2 and aliveAllyCount >= 4 then
				pushDesire = math.max(pushDesire, aliveEnemyCount == 0 and 0.525 or 0.45)
			end
			if isSiegingAncient then
				pushDesire = math.max(pushDesire, 0.5)
			end
		end
		if isTeamPushLane and Fu.GetPosition(bot) >= 4 then
			local laneMode = lane == Lane.Top and BotMode.PushTowerTop
				or (lane == Lane.Mid and BotMode.PushTowerMid or BotMode.PushTowerBot)
			local laneModeAllies = 0
			do
				local i = 1
				while i <= #GetTeamPlayers(GetTeam()) do
					local teamMember = GetTeamMember(i)
					if
						teamMember
						and teamMember ~= bot
						and teamMember:IsAlive()
						and teamMember:GetActiveMode() == laneMode
					then
						laneModeAllies = laneModeAllies + 1
					end
					i = i + 1
				end
			end
			if laneModeAllies >= 3 then
				pushDesire = math.max(pushDesire, maxPushDesire)
			end
		end
	end
	if cohesionBoosts then
		local defendDesire = GetDefendLaneDesire(lane)
		local previousDefendDesire = lastDefendDesire[lane] or 0
		lastDefendDesire[lane] = defendDesire
		if previousDefendDesire > 0.3 and defendDesire < 0.15 then
			pushAfterDefendUntil[lane] = DotaTime() + pushAfterDefendSeconds
		end
		if pushAfterDefendUntil[lane] and DotaTime() < pushAfterDefendUntil[lane] then
			pushDesire = math.max(pushDesire, 0.45)
		end
	end
	-- A fresh kill lifts the high-ground caps. Buyback already returned none above.
	if
		killPush
		and not groupHurt
		and #alliesNearBot >= 2
		and #enemiesNearBot < #alliesNearBot
		and (teamPushLane == nil or teamPushLane == lane)
		and not Push.KillPushRimHeld(bot, lane, killWindow)
	then
		-- One death beats farm (VERYHIGH ~0.9) and loses to a close outpost (0.95).
		-- Two deaths beat the outpost channel itself (0.98 on the point).
		local floor = 0.91
		if killWindow.fresh >= 2 and Fu.GetHP(bot) >= 0.4 then
			floor = 0.99
		end
		if pushDesire < floor then
			KillWindow.LogPush(
				bot,
				lane,
				pushDesire,
				floor,
				killWindow,
				Fu.GetHP(bot),
				gameState.aliveAllyCount,
				gameState.aliveEnemyCount
			)
			pushDesire = floor
		end
	end
	return pushDesire
end
function discountLaneCost(cost, location)
	local alliesNearLocation = #Fu.GetAlliesNearLoc(location, 1600)
	return cost / (1 + 0.25 * alliesNearLocation)
end
function getLaneTargetBuilding(lane)
	local tick = math.floor(GameTime() * 10)
	local cached = laneTargetCache[lane]
	if cached and cached.tick == tick then
		local result = cached.result
		-- A building that died this tenth of a second must not stay the cached target (game 092 t=713: no-lane-target
		-- the second the top T1 fell, while the next tower was already standing).
		-- A null handle is a building that just died: recompute. A live building, or no building, stays cached.
		if result == nil or (not result:IsNull() and result:IsAlive()) then
			return result
		end
	end
	local enemyTeam = GetOpposingTeam()
	local target = nil
	local towerIds = lane == Lane.Top and { Tower.Top1, Tower.Top2, Tower.Top3 }
		or (lane == Lane.Mid and { Tower.Mid1, Tower.Mid2, Tower.Mid3 } or { Tower.Bot1, Tower.Bot2, Tower.Bot3 })
	for _, towerId in ipairs(towerIds) do
		local tower = GetTower(enemyTeam, towerId)
		if tower ~= nil and tower:IsAlive() then
			target = tower
			break
		end
	end
	if not target then
		local barracksIds = lane == Lane.Top and { Barracks.TopRanged, Barracks.TopMelee }
			or (
				lane == Lane.Mid and { Barracks.MidRanged, Barracks.MidMelee }
				or { Barracks.BotRanged, Barracks.BotMelee }
			)
		for _, barracksId in ipairs(barracksIds) do
			local barracks = GetBarracks(enemyTeam, barracksId)
			if barracks ~= nil and barracks:IsAlive() then
				target = barracks
				break
			end
		end
	end
	if not target then
		local baseTower1 = GetTower(enemyTeam, Tower.Base1)
		local baseTower2 = GetTower(enemyTeam, Tower.Base2)
		if baseTower1 ~= nil and baseTower1:IsAlive() then
			target = baseTower1
		elseif baseTower2 ~= nil and baseTower2:IsAlive() then
			target = baseTower2
		end
	end
	if not target then
		local ancient = GetAncient(enemyTeam)
		if ancient ~= nil and ancient:IsAlive() then
			target = ancient
		end
	end
	laneTargetCache[lane] = { tick = tick, result = target }
	return target
end
function Push.WhichLaneToPush(bot, lane)
	local locationState = getLocationState()
	local gameState = getGameState()
	local topLaneCost = 0
	local midLaneCost = 0
	local botLaneCost = 0
	local topLaneFront = locationState.laneFronts[Lane.Top]
	local midLaneFront = locationState.laneFronts[Lane.Mid]
	local botLaneFront = locationState.laneFronts[Lane.Bot]
	local topLaneTarget = getLaneTargetBuilding(Lane.Top)
	local midLaneTarget = getLaneTargetBuilding(Lane.Mid)
	local botLaneTarget = getLaneTargetBuilding(Lane.Bot)
	local alliedHeroes = GetUnitList(UnitType.AlliedHeroes)
	for _, allyHero in ipairs(alliedHeroes) do
		if Fu.IsValidHero(allyHero) then
			local topCost = GetUnitToLocationDistance(allyHero, topLaneFront) * 0.9 * 0.6
			local midCost = GetUnitToLocationDistance(allyHero, midLaneFront) * 0.6
			local botCost = GetUnitToLocationDistance(allyHero, botLaneFront) * 0.9 * 0.6
			if topLaneTarget ~= nil then
				topCost = topCost + GetUnitToUnitDistance(allyHero, topLaneTarget) * 0.9 * 0.4
			end
			if midLaneTarget ~= nil then
				midCost = midCost + GetUnitToUnitDistance(allyHero, midLaneTarget) * 0.4
			end
			if botLaneTarget ~= nil then
				botCost = botCost + GetUnitToUnitDistance(allyHero, botLaneTarget) * 0.9 * 0.4
			end
			-- A human core no longer pulls the team push lane to where they stand (x0.2 before #303): the human is
			-- one hero like the others, and the bots do not walk into a lane in pieces after them.
			local laneWeight = Fu.TeamGroup.LaneCostWeight(Fu.IsCore(allyHero))
			topCost = topCost * laneWeight
			midCost = midCost * laneWeight
			botCost = botCost * laneWeight
			topLaneCost = topLaneCost + topCost
			midLaneCost = midLaneCost + midCost
			botLaneCost = botLaneCost + botCost
		end
	end
	local enemiesAtTop = 0
	local enemiesAtMid = 0
	local enemiesAtBot = 0
	for _, playerId in ipairs(GetTeamPlayers(gameState.enemyTeam)) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo and lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if lastSeen and lastSeen ~= nil then
					if Fu.GetDistance(topLaneFront, lastSeen.location) <= 1600 then
						enemiesAtTop = enemiesAtTop + 1
					elseif Fu.GetDistance(midLaneFront, lastSeen.location) <= 1600 then
						enemiesAtMid = enemiesAtMid + 1
					elseif Fu.GetDistance(botLaneFront, lastSeen.location) <= 1600 then
						enemiesAtBot = enemiesAtBot + 1
					end
				end
			end
		end
	end
	local incomingTeleports = GetIncomingTeleports()
	for _, teleport in ipairs(incomingTeleports) do
		if teleport and Push.IsEnemyTP(teleport.playerid) then
			if Fu.GetDistance(topLaneFront, teleport.location) <= 1600 then
				enemiesAtTop = enemiesAtTop + 1
			elseif Fu.GetDistance(midLaneFront, teleport.location) <= 1600 then
				enemiesAtMid = enemiesAtMid + 1
			elseif Fu.GetDistance(botLaneFront, teleport.location) <= 1600 then
				enemiesAtBot = enemiesAtBot + 1
			end
		end
	end
	topLaneCost = topLaneCost * (0.05 * enemiesAtTop + 1)
	midLaneCost = midLaneCost * (0.05 * enemiesAtMid + 1)
	botLaneCost = botLaneCost * (0.05 * enemiesAtBot + 1)
	local topTier = Push.GetLaneBuildingTier(Lane.Top)
	local midTier = Push.GetLaneBuildingTier(Lane.Mid)
	local botTier = Push.GetLaneBuildingTier(Lane.Bot)
	topLaneCost = topLaneCost * RemapValClamped(topTier, 1, 3, 0.25, 1)
	midLaneCost = midLaneCost * RemapValClamped(midTier, 1, 3, 0.25, 1)
	botLaneCost = botLaneCost * RemapValClamped(botTier, 1, 3, 0.25, 1)
	-- A lane whose next target is a barracks costs less (PushRules.LaneTargetFactor, #324 game 100 28:22-42:15: the
	-- tier factor tops out at 3, so a T3 lane and an exposed barracks lane cost the same and five windows chose T3 top).
	local function targetName(target)
		return target ~= nil and not target:IsNull() and target:GetUnitName() or nil
	end
	topLaneCost = topLaneCost * PushRules.LaneTargetFactor(targetName(topLaneTarget))
	midLaneCost = midLaneCost * PushRules.LaneTargetFactor(targetName(midLaneTarget))
	botLaneCost = botLaneCost * PushRules.LaneTargetFactor(targetName(botLaneTarget))
	local topBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Top)
	local midBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Mid)
	local botBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Bot)
	if topBarracksDown and Fu.Utils.IsAnyBarracksOnLaneAlive(true, Lane.Top) then
		topLaneCost = topLaneCost * 0.15
	end
	if midBarracksDown and Fu.Utils.IsAnyBarracksOnLaneAlive(true, Lane.Mid) then
		midLaneCost = midLaneCost * 0.15
	end
	if botBarracksDown and Fu.Utils.IsAnyBarracksOnLaneAlive(true, Lane.Bot) then
		botLaneCost = botLaneCost * 0.15
	end
	topLaneCost = discountLaneCost(topLaneCost, topLaneFront)
	midLaneCost = discountLaneCost(midLaneCost, midLaneFront)
	botLaneCost = discountLaneCost(botLaneCost, botLaneFront)
	if topLaneCost < midLaneCost and topLaneCost < botLaneCost then
		return Lane.Top
	end
	if midLaneCost < topLaneCost and midLaneCost < botLaneCost then
		return Lane.Mid
	end
	if botLaneCost < topLaneCost and botLaneCost < midLaneCost then
		return Lane.Bot
	end
	return Lane.Mid
end
function Push.IsEnemyTP(playerId)
	local gameState = getGameState()
	for _, enemyPlayerId in ipairs(GetTeamPlayers(gameState.enemyTeam)) do
		if enemyPlayerId == playerId then
			return true
		end
	end
	return false
end
function Push.GetSpecialUnitsNearby(bot, units, range)
	local unitState = getUnitState()
	local specialUnits = { unpack(units) }
	for _, unit in ipairs(unitState.enemyHeroes) do
		if isValidUnit(unit) and Fu.IsInRange(bot, unit, range) then
			local unitName = unit:GetUnitName()
			if
				stringIncludes(unitName, "invoker_forge_spirit")
				or stringIncludes(unitName, "lycan_wolf")
				or stringIncludes(unitName, "eidolon")
				or stringIncludes(unitName, "beastmaster_boar")
				or stringIncludes(unitName, "beastmaster_greater_boar")
				or stringIncludes(unitName, "furion_treant")
				or stringIncludes(unitName, "broodmother_spiderling")
				or stringIncludes(unitName, "skeleton_warrior")
				or stringIncludes(unitName, "warlock_golem")
				or unit:HasModifier("modifier_dominated")
				or unit:HasModifier("modifier_chen_holy_persuasion")
			then
				specialUnits[#specialUnits + 1] = unit
			end
		end
	end
	return specialUnits
end
function Push.IsHealthyInsideFountain(unit)
	return unit:HasModifier("modifier_fountain_aura_buff") and Fu.GetHP(unit) > 0.9 and Fu.GetMP(unit) > 0.85
end
-- The enemy creep in attack range to hit while pushing (#400, maintainer 2026-12-07: "when pushing or defending,
-- always hit enemy creeps"): the lowest-HP one, or the current target while its swing may be on the way
-- (WaveClearRules.PickCreep). units: the push Think's list (enemy creeps and summons within 1600); keep(unit): the
-- Think's own filters (no Roshan / Tormentor, no neutral that is not hitting us, nothing past the enemy tower). nil
-- when none is in range: the Think's old walk to the nearest one runs. The overlay no longer holds a pushing bot for a
-- last hit (RoamRules.PushHitSkipWhy), so the last hits come from here.
-- [SHy-PUSH] wave-hit target= hp= pick=lowest|current inRange= : at most every 5 s per bot.
local WaveClearRules = require(GetScriptDirectory() .. "/lib/systems/wave_clear_rules")
-- Creeps an enemy Roshan's Banner makes damage immune are skipped (#400, BannerGuard; live game on 63eb5ea ~46:00).
local BannerGuard = require(GetScriptDirectory() .. "/lib/systems/banner_guard")
function Push.WaveCreep(bot, units, attackRange, keep)
	local cands, list = {}, {}
	local current = bot:GetAttackTarget()
	local _, bannerLocs = BannerGuard.EnemyBanners(bot)
	for _, unit in ipairs(units or {}) do
		if
			Fu.IsValid(unit)
			and not unit:IsHero()
			and Fu.CanBeAttacked(unit)
			and keep(unit)
			and not BannerGuard.Protected(unit, bannerLocs)
		then
			list[#list + 1] = unit
			cands[#cands + 1] = {
				hp = unit:GetHealth(),
				inRange = GetUnitToUnitDistance(bot, unit) <= attackRange + 50,
				current = unit == current,
			}
		end
	end
	-- An enemy Roshan's Banner in range goes first: its creeps take no damage while it stands, and it dies to a fixed
	-- number of hero hits (pips), so the lowest-HP read against creeps' health means nothing for it (#400).
	for i, unit in ipairs(list) do
		if cands[i].inRange and string.find(unit:GetUnitName() or "", "roshans_banner", 1, true) then
			return unit
		end
	end
	local index, pick = WaveClearRules.PickCreep(cands, function(i)
		local unit = list[i]
		-- A banner's health is in pips: every hero hit takes the same, whatever the damage (#400).
		if string.find(unit:GetUnitName() or "", "roshans_banner", 1, true) then
			return WaveClearRules.BannerHitKills(unit:GetHealth(), unit:GetMaxHealth())
		end
		return Fu.WillKillTarget(
			unit,
			bot:GetAttackDamage() - 1,
			DAMAGE_TYPE_PHYSICAL,
			Fu.GetAttackProDelayTime(bot, unit)
		)
	end)
	if index == nil then
		return nil
	end
	local target = list[index]
	if DotaTime() >= (bot._pushWaveHitLogAt or -999) then
		bot._pushWaveHitLogAt = DotaTime() + 5
		local inRange = 0
		for _, c in ipairs(cands) do
			if c.inRange then
				inRange = inRange + 1
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s wave-hit target=%s hp=%d pick=%s inRange=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				(string.gsub(target:GetUnitName() or "?", "^npc_dota_", "")),
				target:GetHealth(),
				pick,
				inRange
			)
		)
	end
	return target
end
-- #400 (live game on 38657b6, 55:43): a bot the base assignment holds on a rim with an enemy wave at it gets no kill
-- floor, on any lane, its rim's lane included (Huskar: mid rim, push_tower_mid). defend.lua basePushWindow.Floor
-- stamps the hold; DefendLaneRules.KillPushRimHold reads it. The floor's HP check stays live: it is read every call.
-- Line when the rim changes, else every 5 s, per bot (the helper runs for each lane):
-- [SHy-PUSH] kill-push-skip why=base-assigned rim= wave= lane= floor= dead= hp=
do
	local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
	local laneLabel = { [Lane.Top] = "top", [Lane.Mid] = "mid", [Lane.Bot] = "bot" }
	function Push.KillPushRimHeld(bot, lane, killWindow)
		local now = DotaTime()
		if not DefendLaneRules.KillPushRimHold(bot._baseRimHoldAt, bot._baseRimHoldWave, now) then
			return false
		end
		local rim = laneLabel[bot._baseRimHoldLane] or tostring(bot._baseRimHoldLane)
		if rim ~= bot._killPushSkipRim or now >= (bot._killPushSkipLogAt or -999) then
			bot._killPushSkipRim, bot._killPushSkipLogAt = rim, now + 5
			local hp = Fu.GetHP(bot)
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s kill-push-skip why=base-assigned rim=%s wave=%d lane=%s floor=%.2f dead=%d hp=%.2f",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					rim,
					bot._baseRimHoldWave or 0,
					laneLabel[lane] or tostring(lane),
					((killWindow.fresh or 0) >= 2 and hp >= 0.4) and 0.99 or 0.91,
					killWindow.fresh or 0,
					hp
				)
			)
		end
		return true
	end
end
function Push.GetAllyHeroesAttackingUnit(unit)
	local unitState = getUnitState()
	local attackers = {}
	for _, allyHero in ipairs(unitState.alliedHeroes) do
		if
			Fu.IsValidHero(allyHero)
			and not Fu.IsSuspiciousIllusion(allyHero)
			and not Fu.IsMeepoClone(allyHero)
			and allyHero:GetAttackTarget() == unit
		then
			attackers[#attackers + 1] = allyHero
		end
	end
	return attackers
end
function Push.GetAllyCreepsAttackingUnit(unit)
	local unitState = getUnitState()
	local attackers = {}
	for _, creep in ipairs(unitState.alliedCreeps) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == unit then
			attackers[#attackers + 1] = creep
		end
	end
	return attackers
end
function Push.GetLaneBuildingTier(lane)
	local gameState = getGameState()
	local enemyTeam = gameState.enemyTeam
	if lane == Lane.Top then
		if GetTower(enemyTeam, Tower.Top1) ~= nil then
			return 1
		elseif GetTower(enemyTeam, Tower.Top2) ~= nil then
			return 2
		elseif
			GetTower(enemyTeam, Tower.Top3) ~= nil
			or GetBarracks(enemyTeam, Barracks.TopMelee) ~= nil
			or GetBarracks(enemyTeam, Barracks.TopRanged) ~= nil
		then
			return 3
		else
			return 4
		end
	elseif lane == Lane.Mid then
		if GetTower(enemyTeam, Tower.Mid1) ~= nil then
			return 1
		elseif GetTower(enemyTeam, Tower.Mid2) ~= nil then
			return 2
		elseif
			GetTower(enemyTeam, Tower.Mid3) ~= nil
			or GetBarracks(enemyTeam, Barracks.MidMelee) ~= nil
			or GetBarracks(enemyTeam, Barracks.MidRanged) ~= nil
		then
			return 3
		else
			return 4
		end
	elseif lane == Lane.Bot then
		if GetTower(enemyTeam, Tower.Bot1) ~= nil then
			return 1
		elseif GetTower(enemyTeam, Tower.Bot2) ~= nil then
			return 2
		elseif
			GetTower(enemyTeam, Tower.Bot3) ~= nil
			or GetBarracks(enemyTeam, Barracks.BotMelee) ~= nil
			or GetBarracks(enemyTeam, Barracks.BotRanged) ~= nil
		then
			return 3
		else
			return 4
		end
	end
	return 1
end
function Push.HasBackdoorProtect(building)
	return building:HasModifier("modifier_fountain_glyph")
		or building:HasModifier("modifier_backdoor_protection")
		or building:HasModifier("modifier_backdoor_protection_in_base")
		or building:HasModifier("modifier_backdoor_protection_active")
end
function Push.IsAnyTargetBackdooredAt(bot, lane)
	local locationState = getLocationState()
	local unitState = getUnitState()
	local laneFront = locationState.laneFronts[lane]
	local nearestBuilding = nil
	local nearestDistance = math.huge
	for _, building in ipairs(unitState.enemyBuildings) do
		if Fu.IsValidBuilding(building) then
			local distance = GetUnitToLocationDistance(building, laneFront)
			if distance < nearestDistance then
				nearestBuilding = building
				nearestDistance = distance
			end
		end
	end
	return not not (nearestBuilding and Push.HasBackdoorProtect(nearestBuilding))
end
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
enemyAncient = nil
lastThreatTick = -1
teamPushLane = nil
enemyHeroesAtAncient = 0
enemyHeroesOnHighGround = 0
laneFrontHasEnemies = {}
wasDefendPinged = false
recentDefendTime = 0
maxPushDesire = 0.525
lockedPushLane = nil
lockedPushLaneUntil = 0
cohesionBoosts = nil
pushAfterDefendUntil = {}
lastDefendDesire = {}
pushAfterDefendSeconds = 10
stateCacheSeconds = 0.5
local botStateCacheSeconds = 0.2
gameStateCache = nil
locationStateCache = nil
unitStateCache = nil
local botStateCache = {}
local function getBotState(bot, targetLocation)
	local now = DotaTime()
	local playerId = bot:GetPlayerID()
	local cached = botStateCache[playerId]
	if cached and now - cached.lastUpdate < botStateCacheSeconds then
		return cached
	end
	local location = bot:GetLocation()
	local attackRange = bot:GetAttackRange()
	local gameState = getGameState()
	botStateCache[playerId] = {
		lastUpdate = now,
		botId = playerId,
		attackRange = attackRange,
		location = location,
		hp = Fu.GetHP(bot),
		mp = Fu.GetMP(bot),
		nearbyTowers = bot:GetNearbyTowers(1200, true),
		nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1200, false),
		nearbyCreeps = bot:GetNearbyCreeps(1600, true),
		attackTarget = bot:GetAttackTarget(),
		distanceToAncient = gameState.enemyAncient and GetUnitToUnitDistance(bot, gameState.enemyAncient) or math.huge,
		distanceToTargetLoc = targetLocation and GetUnitToLocationDistance(bot, targetLocation) or 0,
	}
	return botStateCache[playerId]
end
local targetLockSeconds = 1.2
local switchTargetMargin = 0.25
local maxTargetDistance = 2600
local rangedBarracksCost = 0
local meleeBarracksCost = 0.1
local tier3TowerCost = 0.5
local baseTowerCost = 1.8
ancientThreatRadius = 2200
local targetLocks = {}
local hasLocalization, Localization = pcall(require, GetScriptDirectory() .. "/lib/systems/localization")
if not hasLocalization then
	Localization = {
		Get = function()
			return nil
		end,
	}
end
local FarmDefend = require(GetScriptDirectory() .. "/lib/systems/farm_defend")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
local function getLocalizedLine(key)
	local lines = Localization.Get(key)
	if type(lines) == "table" and #lines > 0 then
		return lines[RandomInt(1, #lines)]
	end
	if type(lines) == "string" then
		return lines
	end
	return nil
end
-- Finish hold (#12, game 072 10:11-10:38: Undying and Winter Wyvern had Radiant's bottom T1 at 970 HP with 1006
-- damage in 5s and nobody defending, but the push fell to 0 every other think, the step walked to creeps 1250 away,
-- and Wyvern TP'd to a creep-only defend; the tower lived). Once FinishTower fires, the push holds at 0.9 on that lane
-- through every gate while PushRules.FinishHold says so: no TP out, PushThink hits the tower.
-- Lines: [SHy-PUSH] finish-hold why=gate:<the gate it overrode> (throttled), finish-drop why=, finish-done.
-- Our heroes at a tower for the finish rules, and their damage over 5s (#12). A human counts only while attacking the
-- tower (#305, game 095 t=537: Weaver alone at Dire's bottom T1 with the human near but not hitting read
-- `allies=2 dmg5s=1291`; the tower lost about 100 per 5s, and the hold took Weaver from 92% to 25%).
-- radius: 1200 unless given (a Glyphed tower: PushRules.FINISH_GLYPH_HITTER_RANGE, game 106 fix A.1).
-- Third: how many of them attack the tower now (game 107 fix A.1, evidence for the estimate: at t=1435 the five that
-- read dmg5s=3036 were still walking in).
function Push.TowerHitters(tower, radius)
	local allies, damage5s, hitting = 0, 0, 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(tower:GetLocation(), radius or 1200) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local onTower = ally:GetAttackTarget() == tower
			if ally:IsBot() or onTower then
				allies = allies + 1
				damage5s = damage5s + (ally:GetEstimatedDamageToTarget(true, tower, 5.0, DAMAGE_TYPE_ALL) or 0)
				if onTower then
					hitting = hitting + 1
				end
			end
		end
	end
	return allies, damage5s, hitting
end
-- The damage our heroes' attacks land on a tower from startAt (seconds from now: the Glyph's end, 0 without one) to
-- startAt + window (PushRules.FinishLastHit, #12 game 119 fix V). Counted as Push.TowerHitters counts (bots, and a
-- human only while it attacks the tower; not a bot in its finish drop-out), within
-- PushRules.FINISH_GLYPH_HITTER_RANGE; each walks into its attack range, winds up, and a ranged attack flies
-- (PushRules.HitsInWindow). Per hit: the tower's
-- GetActualIncomingDamage of the hero's attack damage; on a Glyphed (invulnerable) tower that read is unverified and
-- may be 0, so then the Dota armor formula 1 - 0.06a / (1 + 0.06|a|) on the tower's armor.
function Push.TowerLastHitDamage(tower, startAt, window)
	local total = 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(tower:GetLocation(), PushRules.FINISH_GLYPH_HITTER_RANGE) or {}) do
		if
			Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and (ally:IsBot() or ally:GetAttackTarget() == tower)
			and DotaTime() >= (ally._finishDropOutUntil or -999)
		then
			local ok, damage = pcall(function()
				local raw = ally:GetAttackDamage() or 0
				local perHit = tower:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
				if type(perHit) ~= "number" or perHit <= 0 then
					local armor = tower:GetArmor() or 0
					perHit = raw * (1 - 0.06 * armor / (1 + 0.06 * math.abs(armor)))
				end
				local reach = ally:GetAttackRange() + ally:GetBoundingRadius() + tower:GetBoundingRadius()
				local distance = GetUnitToUnitDistance(ally, tower)
				local travel = math.max(0, distance - reach) / math.max(100, ally:GetCurrentMovementSpeed() or 0)
				local windup = (ally:GetAttackPoint() or 0.3) / math.max(0.1, ally:GetAttackSpeed() or 1)
				local projectile = ally:GetAttackProjectileSpeed() or 0
				local flight = 0
				if ally:GetAttackRange() > 300 and projectile > 0 then
					flight = math.min(distance, reach) / projectile
				end
				local hits = PushRules.HitsInWindow(startAt, window, travel, windup, ally:GetSecondsPerAttack(), flight)
				return hits * perHit
			end)
			if ok and type(damage) == "number" then
				total = total + damage
			end
		end
	end
	return total
end
-- The HP an enemy tower really lost, scaled to 5s (PushRules.RealDamage5s, game 107 fix A.1), or nil while there are
-- under PushRules.FINISH_REAL_MIN_SPAN seconds of samples. Samples are taken by every call (at most every 0.2s, any
-- bot of this team); a Glyphed or unseen tower drops its samples.
local towerHpSamples = {}
local towerRealLast = {}
function Push.TowerRealDamage5s(tower)
	if not Push.IsBuildingStanding(tower) or not tower:CanBeSeen() or tower:HasModifier("modifier_fountain_glyph") then
		towerHpSamples[tower] = nil
		return nil
	end
	local now = DotaTime()
	local samples = towerHpSamples[tower]
	if samples == nil then
		samples = {}
		towerHpSamples[tower] = samples
	end
	local last = samples[#samples]
	if last == nil or now - last.t >= 0.2 then
		samples[#samples + 1] = { t = now, hp = tower:GetHealth() }
	end
	local real5s = PushRules.RealDamage5s(samples, now)
	if real5s ~= nil and real5s > 0 then
		towerRealLast[tower] = { at = now, real5s = real5s }
	end
	return real5s
end
-- The last measured loss over 5s above 0 that is at most maxAge seconds old (a Glyph or a step-out in between drops the
-- samples, #324 game 110 t=1614-1622), else nil. Read by the window finish (PushRules.FinishArmDamage windowReal5s) with
-- FINISH_WINDOW_REAL_AGE: game 110's last read before the window was 8s old at its start (a choice).
Push.FINISH_WINDOW_REAL_AGE = 12
function Push.TowerRealDamageRecent(tower, maxAge)
	local last = towerRealLast[tower]
	if last == nil or DotaTime() - last.at > maxAge then
		return nil
	end
	return last.real5s
end
-- The enemy likely holds the Aegis (PushRules.EnemyAegisLikely; game 107 fix A.1).
function Push.EnemyAegisLikely()
	local advantage = advantageByTeam[GetTeam()]
	return PushRules.EnemyAegisLikely(
		Fu.GetRoshanKillTime(),
		DotaTime(),
		Fu.IsModeTurbo(),
		advantage ~= nil and advantage.aegisSeenAt or nil
	)
end
-- The tower shoots this bot and no allied lane creep stands in its reach to take the shots back (#305, game 095 t=544:
-- `in-enemy-tower ... towerOnMe=true holders=0`, the hold kept Weaver hitting it).
function Push.TowerTanking(bot, tower)
	if tower:GetAttackTarget() ~= bot then
		return false
	end
	local okRange, range = pcall(function()
		return tower:GetAttackRange()
	end)
	local reach = ((okRange and type(range) == "number" and range > 0) and range or 700) + 100
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() and GetUnitToUnitDistance(creep, tower) <= reach then
			return false
		end
	end
	return true
end
-- A building that has not fallen: the handle is there and alive, seen or not (#12, game 099: Fu.IsValidBuilding
-- rejects unseen buildings, so `finish-done why=fell` at t=1600 and
-- `lane-done-result fell=yes` for badguys_tower4 at 2704 and 2714 printed for towers that stood until 1618 and 2889).
function Push.IsBuildingStanding(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end
-- Every enemy hero alive (for PushRules.FinishArmHgBlocked).
function Push.AllEnemiesAlive()
	local players = GetTeamPlayers(GetOpposingTeam()) or {}
	for _, playerId in pairs(players) do
		if not IsHeroAlive(playerId) then
			return false
		end
	end
	return #players > 0
end
-- No finish on a tier 3+ tower while every enemy hero is alive and about as many come as we have at it
-- (PushRules.FinishArmHgBlocked, game 106 fix A.3). Line: finish-tower-skip why=hg-coming (Push.LogFinishTowerSkip).
function Push.FinishHgBlocked(bot, lane, tower, allies)
	local tier = PushRules.TowerTier(tower:GetUnitName())
	if (tier or 0) < 3 then
		return false
	end
	local blocked = PushRules.FinishArmHgBlocked({
		tier = tier,
		allEnemiesAlive = Push.AllEnemiesAlive(),
		coming = #(Fu.GetEnemiesNearLoc(tower:GetLocation(), PushRules.FINISH_COMING_RANGE) or {}),
		allies = allies,
	})
	if blocked then
		Push.LogFinishTowerSkip(bot, lane, tower, "hg-coming")
	end
	return blocked
end
-- The lane a low tower in reach is finished on (game 106 fix A.2; tower names of T4s carry no lane): the bot's push
-- lane when it is in a push mode, else the lane whose front is nearest the tower. One lane, so the three lanes'
-- GetPushDesire calls do not take the hold from each other.
function Push.LowInReachLane(bot, tower)
	local mode = bot:GetActiveMode()
	if mode == BotMode.PushTowerTop then
		return Lane.Top
	elseif mode == BotMode.PushTowerMid then
		return Lane.Mid
	elseif mode == BotMode.PushTowerBot then
		return Lane.Bot
	end
	local best, bestDist = nil, math.huge
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local dist = getLocationToLocationDistance(GetLaneFrontLocation(GetTeam(), lane, 0), tower:GetLocation())
		if dist < bestDist then
			best, bestDist = lane, dist
		end
	end
	return best
end
-- A finish armed past this lane's gates (game 106 fix A.1 / A.2): FinishTower runs only after the not-team-lane gate
-- and refuses a tower 2500+ from this lane's front, so neither a held finish whose Glyph just ended (the front had
-- jumped to 8991) nor a low tower next to a bot of another lane (Sniper 346 from a 409 HP T4) was armed. (FinishTower
-- lets a low tower in reach on this lane through since #87 item 149; with 2+ of ours there it arms first, so this arm
-- covers the lone bot and the re-arm.)
--   re-arm        the tower of this bot's hold on this lane, within PushRules.FINISH_REARM_SECONDS of a drop that
--                 PushRules.FinishReArmAfter lets back (alone, tanking, slow), with 2+ of ours there whose 5s damage
--                 beats its HP
--   low-in-reach  PushRules.LowInReach with our 5s damage at it beating its HP (the hold drops "slow" otherwise), on
--                 Push.LowInReachLane only
-- Not while any hold of this bot is on that tower, in a finish block, or on a tower a fort or T4 window skips; not on a
-- tier 3+ tower with every enemy alive and enough coming (Push.FinishHgBlocked). Arms bot._finishHold (FinishHoldDesire
-- then holds the push at 0.9 through every gate). Line (5s per bot): [SHy-PUSH] finish-tower why=low-in-reach|re-arm.
function Push.FinishExemptArm(bot, lane)
	local tower = (bot:GetNearbyTowers(PushRules.LOW_IN_REACH_RANGE, true) or {})[1]
	if not Fu.IsValidBuilding(tower) or not tower:IsAlive() then
		return false
	end
	local hold = bot._finishHold
	if hold ~= nil and hold.tower == tower then
		return false
	end
	local now = DotaTime()
	local block = bot._finishBlock
	if block ~= nil and block.tower == tower and now < block.untilAt then
		return false
	end
	local why = nil
	local reArm = bot._finishReArm
	local towerHp = tower:GetHealth()
	local hpRatio = towerHp / math.max(1, tower:GetMaxHealth())
	local towerAllies, damage5s = 0, 0
	if reArm ~= nil and reArm.tower == tower and reArm.lane == lane and now < reArm.untilAt then
		towerAllies, damage5s = Push.TowerHitters(tower)
		if towerAllies >= 2 and damage5s >= towerHp then
			why = "re-arm"
		end
	end
	local enemiesNear = 0
	if why == nil and hpRatio < PushRules.LOW_IN_REACH_HP then
		towerAllies, damage5s = Push.TowerHitters(tower)
		enemiesNear = #(Fu.GetEnemiesNearLoc(tower:GetLocation(), 1200) or {})
		local low = PushRules.LowInReach({
			attackable = Fu.CanBeAttacked(tower) and not Push.HasBackdoorProtect(tower),
			hpRatio = hpRatio,
			distance = GetUnitToUnitDistance(bot, tower),
			enemiesNear = enemiesNear,
			alliesNear = towerAllies,
		})
		if low and damage5s >= towerHp and Push.LowInReachLane(bot, tower) == lane then
			why = "low-in-reach"
		end
	end
	if why == nil then
		return false
	end
	local fortWindow = Push.WindowFort()
	if fortWindow ~= nil and not Push.FortWindowAllowsUnit(bot, fortWindow, tower, Push.FortOpen(fortWindow)) then
		Push.LogFinishTowerSkip(bot, lane, tower, "fort-window")
		return false
	end
	if Push.WindowT4(lane) ~= nil and not Push.T4WindowAllowsUnit(tower) then
		Push.LogFinishTowerSkip(bot, lane, tower, "t4-window")
		return false
	end
	if Push.FinishHgBlocked(bot, lane, tower, towerAllies) then
		return false
	end
	bot._finishHold = { lane = lane, tower = tower, start = now, lowInReach = why == "low-in-reach" }
	bot._finishTowerAt = now
	local logKey = why .. "|" .. tostring(tower) .. "|" .. tostring(lane)
	if (bot._finishExemptLogKey ~= logKey or now >= (bot._finishExemptLogAt or -999)) and not Fu.IsMeepoClone(bot) then
		bot._finishExemptLogKey, bot._finishExemptLogAt = logKey, now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s finish-tower why=%s hp=%d ratio=%.2f dmg5s=%d allies=%d enemies=%d dist=%d lane=%s tower=%s",
				now,
				ShortHeroName(bot),
				why,
				towerHp,
				hpRatio,
				math.floor(damage5s),
				towerAllies,
				enemiesNear,
				math.floor(GetUnitToUnitDistance(bot, tower)),
				tostring(lane),
				(string.gsub(tower:GetUnitName(), "npc_dota_", ""))
			)
		)
	end
	return true
end
-- A kept finish hold that beat another rule (#12, live game 213; the maintainer, 30:00: "tower hp is low and we can
-- finish fast, keep attacking even if no ally creep nearby"). over=:
--   no-real-hits  the quick-finish wait kept a hold the no-real-hits check would have dropped (PushRules.FinishHitsWait)
--   last-hit-expiry  the last-hit override past its first window, kept by the measured loss (PushRules.FinishRealKills)
--   deflect-walk  a quick finish (PushRules.FinishQuick) ended this bot's tower-deflect walk-out on that tower
--                 (bot._deaggroWalk, ability_item_usage_generic.lua): the walk-out holds the mode Thinks, so the
--                 finish's attack order never ran (game 213 t=1801-1805, Primal Beast and Io walked out at 247 HP)
-- Line, once per 3s per bot and over=: [SHy-PUSH] t= <hero> finish-over=<over> towerHp= dmg5s= real= hitting=
-- hitFor= sinceGo= lane=
function Push.LogFinishOver(bot, hold, s, why, now)
	local over = nil
	if why == "ok" and select(2, PushRules.FinishNoRealHits(s)) then
		over = "no-real-hits"
	elseif why == "last-hit" and s.lastHitExpired then
		over = "last-hit-expiry"
	end
	local walk = bot._deaggroWalk
	if type(walk) == "table" and walk.tower == hold.tower and PushRules.FinishQuick(s) then
		bot._deaggroWalk = nil
		over = "deflect-walk"
	end
	if over == nil or Fu.IsMeepoClone(bot) then
		return
	end
	local logAt = hold.overLogAt or {}
	hold.overLogAt = logAt
	if now < (logAt[over] or -999) then
		return
	end
	logAt[over] = now + 3
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s finish-over=%s towerHp=%d dmg5s=%d real=%s hitting=%s hitFor=%.1f sinceGo=%.1f lane=%s",
			now,
			ShortHeroName(bot),
			over,
			s.towerHp or 0,
			math.floor(s.damage5s or 0),
			s.real5s ~= nil and tostring(math.floor(s.real5s)) or "-",
			tostring(s.hitting or "-"),
			s.hitFor or 0,
			s.sinceGo or 0,
			tostring(hold.lane)
		)
	)
end
-- A unit's attack reach on a tower, centre to centre: its attack range plus both bounding radii (as
-- Push.TowerLastHitDamage reads it); 0 when the read fails.
function Push.TowerAttackReach(unit, tower)
	local ok, reach = pcall(function()
		return unit:GetAttackRange() + unit:GetBoundingRadius() + tower:GetBoundingRadius()
	end)
	return ok and type(reach) == "number" and reach or 0
end
-- Our heroes walking in on a tower this bot tanks alone (PushRules.FinishTankAlone, #87 item 149): bots only (a human
-- counts at a tower only while it attacks it, as in Push.TowerHitters), within PushRules.FINISH_COMING_RANGE of it (the
-- range the enemies' count reads), not in a finish drop-out or a tower exit walk, each read by
-- PushRules.FinishWalkInSecs. One inside its reach counts while its own finish hold on this tower reached it moments
-- ago and it attacks nothing else (its first hit pending, #87 game 244 fix). Returns how many, the second fastest
-- one's seconds to its reach, and how many of them are such allies in reach.
function Push.FinishAlliesWalkingIn(bot, tower)
	local now = DotaTime()
	local towerLoc = tower:GetLocation()
	local secsList = {}
	local inReach = 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(towerLoc, PushRules.FINISH_COMING_RANGE) or {}) do
		if
			ally ~= bot
			and Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and ally:IsBot()
			and now >= (ally._finishDropOutUntil or -999)
			and now >= (ally._towerExitUntil or -999)
		then
			local ok, secs = pcall(function()
				local loc, velocity = ally:GetLocation(), ally:GetVelocity()
				-- Its own hold on this tower: the seconds since it first had the tower in its reach (0: not stamped
				-- yet, its own think has not run since it got there).
				local allyHold = ally._finishHold
				local inReachFor = nil
				if allyHold ~= nil and allyHold.tower == tower then
					inReachFor = allyHold.reachAt ~= nil and now - allyHold.reachAt or 0
				end
				local target = ally:GetAttackTarget()
				return PushRules.FinishWalkInSecs({
					alive = ally:IsAlive(),
					retreating = ally:GetActiveMode() == BOT_MODE_RETREAT or Fu.IsRetreating(ally),
					gap = GetUnitToUnitDistance(ally, tower) - Push.TowerAttackReach(ally, tower),
					speed = ally:GetCurrentMovementSpeed(),
					vx = velocity.x,
					vy = velocity.y,
					tx = towerLoc.x - loc.x,
					ty = towerLoc.y - loc.y,
					inReachFor = inReachFor,
					otherTarget = target ~= nil and target ~= tower,
				})
			end)
			if ok and secs ~= nil then
				secsList[#secsList + 1] = secs
				if secs == 0 then
					inReach = inReach + 1
				end
			end
		end
	end
	local count, secs = PushRules.FinishWalkInCount(secsList)
	return count, secs, inReach
end
-- A kept finish hold that passed a drop of the old rules (#87 item 149, PushRules.FinishKeepWhy). Line, once per 3s
-- per bot and why=: [SHy-PUSH] t= <hero> finish-hold-keep why=allies-coming|tank-yield|walk-in n= eta= reach= dist=
-- held= towerHp= hp= real= hitting= lane= inReach= (n: allies walking in, eta: the second one's seconds, reach:
-- seconds since this bot reached its attack reach on the tower, "-": not yet; inReach: those of n already in their
-- reach with the first hit pending, #87 game 244 fix).
function Push.LogFinishKeep(bot, hold, s, keepWhy, now, dist)
	if keepWhy == nil or Fu.IsMeepoClone(bot) then
		return
	end
	local logAt = hold.keepLogAt or {}
	hold.keepLogAt = logAt
	if now < (logAt[keepWhy] or -999) then
		return
	end
	logAt[keepWhy] = now + 3
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s finish-hold-keep why=%s n=%s eta=%s reach=%s dist=%d held=%.1f towerHp=%d hp=%.2f real=%s hitting=%s lane=%s inReach=%s",
			now,
			ShortHeroName(bot),
			keepWhy,
			tostring(s.alliesWalkingIn or "-"),
			s.walkInSecs ~= nil and string.format("%.1f", s.walkInSecs) or "-",
			type(s.reachAge) == "number" and string.format("%.1f", s.reachAge) or "-",
			math.floor(dist or 0),
			s.age or 0,
			s.towerHp or 0,
			s.hp or 0,
			s.real5s ~= nil and tostring(math.floor(s.real5s)) or "-",
			tostring(s.hitting or "-"),
			tostring(hold.lane),
			tostring(s.alliesInReach or "-")
		)
	)
end
-- The item think asks (ability_item_usage_generic.lua Usage.DeflectFinishYield): does this bot's no-creep
-- tower-deflect walk-out yield to its finish hold on `tower` (PushRules.FinishDeflectYield, #87 game 244 fix)? Yes
-- while the hold was kept within the last second and its yield read (FinishHoldDesire, hold.yieldRead) is under a
-- second old and says so. Line, once per 5s per bot: [SHy-PUSH] t= <hero> deflect-yield why=finish towerHp= ratio=
-- allies= hp= from=no-creep|siege-only phase=start|walk lane= (phase=start: no walk-out was started; walk: a running
-- one ended, its tower-deflect-walk-end why=finish follows).
function Push.FinishDeflectYieldNow(bot, tower, from, phase)
	local now = DotaTime()
	local hold = bot._finishHold
	local read = hold ~= nil and hold.yieldRead or nil
	if
		read == nil
		or hold.tower ~= tower
		or not read.ok
		or now - read.at > 1
		or now - (bot._finishHoldActiveAt or -999) > 1
	then
		return false
	end
	if now >= (bot._deflectYieldLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._deflectYieldLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s deflect-yield why=finish towerHp=%d ratio=%.2f allies=%d hp=%.2f from=%s phase=%s lane=%s",
				now,
				ShortHeroName(bot),
				read.towerHp or 0,
				read.ratio or 0,
				read.allies or 0,
				Fu.GetHP(bot),
				tostring(from),
				tostring(phase),
				tostring(hold.lane)
			)
		)
	end
	return true
end
local function FinishHoldDesire(bot, lane, desire)
	local hold = bot._finishHold
	if hold == nil or hold.lane ~= lane then
		return desire
	end
	local now = DotaTime()
	local tower = hold.tower
	-- Standing (not fallen) and seen are two reads: a tower out of sight failed Fu.IsValidBuilding and the hold ended as
	-- "fell"; it now ends as "unseen". (A Glyphed tower passes it: game 099 printed finish-drop why=tanking / enemies
	-- with towerHp during Glyph waits.)
	local towerAlive = Push.IsBuildingStanding(tower)
	local towerSeen = towerAlive and tower:CanBeSeen()
	local allies, damage5s, enemiesNear, hitting = 0, 0, 0, nil
	local tanking = false
	-- The Glyph wait stands 970-1370 from the tower: our heroes count from PushRules.FINISH_GLYPH_HITTER_RANGE while it
	-- runs (game 106 fix A.1: all five dropped why=alone during the wait).
	local glyphed = towerSeen and tower:HasModifier("modifier_fountain_glyph")
	if towerSeen then
		allies, damage5s, hitting = Push.TowerHitters(tower, glyphed and PushRules.FINISH_GLYPH_HITTER_RANGE or nil)
		enemiesNear = #(Fu.GetEnemiesNearLoc(tower:GetLocation(), 1200) or {})
		tanking = Push.TowerTanking(bot, tower)
	end
	-- A low tower in reach (game 106 fix A.2): one bot may finish it while no enemy hero is near.
	local lowInReach = hold.lowInReach == true
		and towerSeen
		and tower:GetHealth() / math.max(1, tower:GetMaxHealth()) < PushRules.LOW_IN_REACH_HP
	-- Focused (game 106 fix A.3): an enemy hero hit this bot lately, or the tower shoots it; the tower's 5s damage on it.
	local towerOnBot = towerSeen and tower:GetAttackTarget() == bot
	local focused = towerOnBot or bot:WasRecentlyDamagedByAnyHero(PushRules.FINISH_FOCUS_SECONDS)
	local towerDamage5s = 0
	if towerOnBot then
		local okDamage, value = pcall(function()
			return tower:GetEstimatedDamageToTarget(true, bot, 5.0, DAMAGE_TYPE_PHYSICAL)
		end)
		towerDamage5s = okDamage and type(value) == "number" and value or 0
	end
	-- The arriving enemies and their damage on this bot (PushRules.FinishHold "stronger" / "outdamaged", game 104 fix 7).
	local enemiesComing, enemyDamage5s = 0, 0
	if towerSeen then
		enemiesComing = #(Fu.GetEnemiesNearLoc(tower:GetLocation(), PushRules.FINISH_COMING_RANGE) or {})
		if enemiesComing > 0 then
			for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
					enemyDamage5s = enemyDamage5s
						+ (enemy:GetEstimatedDamageToTarget(true, bot, 5.0, DAMAGE_TYPE_ALL) or 0)
				end
			end
		end
	end
	local finishState = getGlobalGameState()
	local nwLead = (finishState.teamNetworth or 0) - (finishState.enemyNetworth or 0)
	-- The behind-stop gate's reads (PushRules.FinishHold "behind", game 107 fix A.1).
	local behindStop = bot._pushGate == "behind-stop"
	local real5s = towerSeen and Push.TowerRealDamage5s(tower) or nil
	local enemyAegis = behindStop and Push.EnemyAegisLikely() or false
	-- The last hit (PushRules.FinishLastHit, game 119 fix V): the Glyph's time left (the modifier, else 7s from when this
	-- hold first saw it) and our hits on the tower in the window after it. Read only when a drop it overrides can come
	-- (enemies coming, or the behind-stop gate) and the Glyph is short enough.
	local glyphLeft, ourHits1s = 0, nil
	if glyphed then
		hold.glyphSeenAt = hold.glyphSeenAt or now
		glyphLeft = PushRules.GlyphLeft(Push.GlyphRemaining and Push.GlyphRemaining(tower), now - hold.glyphSeenAt)
	else
		hold.glyphSeenAt = nil
	end
	if towerSeen and (enemiesComing > 0 or behindStop) and glyphLeft <= PushRules.FINISH_LAST_HIT_GLYPH_LEFT then
		ourHits1s = Push.TowerLastHitDamage(tower, glyphLeft, PushRules.FINISH_LAST_HIT_SECONDS)
	end
	-- The Glyph pauses the hold (PushRules.FinishHold): its seconds don't count toward the 15s cap.
	if glyphed and hold.lastAt ~= nil then
		hold.paused = (hold.paused or 0) + math.max(0, now - hold.lastAt)
	end
	-- The quick-finish wait (PushRules.FinishHitsWait, live game 213 30:00): since when the tower could be hit (the
	-- hold's start, else the Glyph's end; the Glyph clears the HP samples) and how long our heroes hit it since then.
	if glyphed then
		hold.goAt, hold.hitFor = now, 0
	elseif hold.goAt == nil then
		hold.goAt, hold.hitFor = hold.start or now, 0
	elseif (hitting or 0) >= 1 and hold.lastAt ~= nil then
		hold.hitFor = (hold.hitFor or 0) + math.min(0.5, math.max(0, now - hold.lastAt))
	end
	hold.lastAt = now
	-- The no-real-hits grace counts from this bot's attack reach on the tower (PushRules.FinishGraceAge, #87 item 149):
	-- stamped the first think it is there or attacks the tower, never reset on this hold (a walk-out does not restart
	-- it); Glyph seconds after the stamp do not count.
	local reachDist = towerSeen and GetUnitToUnitDistance(bot, tower) or nil
	if
		hold.reachAt == nil
		and towerSeen
		and (bot:GetAttackTarget() == tower or reachDist <= Push.TowerAttackReach(bot, tower))
	then
		hold.reachAt, hold.reachPaused = now, hold.paused or 0
	end
	-- Our heroes walking in on the tower (PushRules.FinishTankAlone, #87 item 149): read only while the tower shoots
	-- this bot with no creep (tanking) and has no Glyph.
	local alliesWalkingIn, walkInSecs, alliesInReach = nil, nil, nil
	if tanking and not glyphed then
		alliesWalkingIn, walkInSecs, alliesInReach = Push.FinishAlliesWalkingIn(bot, tower)
	end
	-- The tower-deflect walk-out yields to this hold (PushRules.FinishDeflectYield, #87 game 244 fix): our other
	-- heroes at the tower (Push.TowerHitters' count without this bot) and the tower's damage on this bot, read as if it
	-- shot it while it does not yet (the walk-out starts on its first shot). Stamped on the hold for the item think
	-- (Push.FinishDeflectYieldNow); the hold's tanking drop waits on it too.
	local yieldTowerHp = towerSeen and tower:GetHealth() or 0
	local yieldRatio = towerSeen and yieldTowerHp / math.max(1, tower:GetMaxHealth()) or 1
	local selfCounted = reachDist ~= nil
		and reachDist <= (glyphed and PushRules.FINISH_GLYPH_HITTER_RANGE or 1200)
		and bot:IsBot()
	local yieldAllies = math.max(0, allies - (selfCounted and 1 or 0))
	local yieldTowerDamage5s = towerDamage5s
	if not towerOnBot and towerSeen and not glyphed and yieldRatio < PushRules.FINISH_REAL_HP then
		local okDamage, value = pcall(function()
			return tower:GetEstimatedDamageToTarget(true, bot, 5.0, DAMAGE_TYPE_PHYSICAL)
		end)
		yieldTowerDamage5s = okDamage and type(value) == "number" and value or 0
	end
	local deflectYield, yieldWhy = PushRules.FinishDeflectYield({
		holding = towerAlive and towerSeen,
		glyphed = glyphed,
		towerHp = yieldTowerHp,
		towerHpRatio = yieldRatio,
		allies = yieldAllies,
		health = bot:GetHealth(),
		hp = Fu.GetHP(bot),
		towerDamage5s = yieldTowerDamage5s,
		damage5s = damage5s,
		real5s = real5s,
	})
	hold.yieldRead = {
		at = now,
		ok = deflectYield,
		why = yieldWhy,
		allies = yieldAllies,
		ratio = yieldRatio,
		towerHp = yieldTowerHp,
	}
	local finishInputs = {
		towerAlive = towerAlive,
		towerSeen = towerSeen,
		glyphed = glyphed,
		-- Not for a small threat another hero answers (Push.SmallThreatKept, game 138 74:02).
		baseThreat = (baseThreat.heroes or 0) >= 1 and not (Push.SmallThreatKept() and not Push.SmallThreatSent(bot)),
		allies = allies,
		enemiesNear = enemiesNear,
		damage5s = damage5s,
		towerHp = towerSeen and tower:GetHealth() or 0,
		hp = Fu.GetHP(bot),
		age = now - hold.start - (hold.paused or 0),
		tanking = tanking,
		enemiesComing = enemiesComing,
		nwLead = nwLead,
		enemyDamage5s = enemiesComing > 0 and enemyDamage5s or nil,
		health = bot:GetHealth(),
		lowInReach = lowInReach,
		focused = focused,
		towerDamage5s = towerDamage5s,
		behindStop = behindStop,
		enemyAegis = enemyAegis,
		real5s = real5s,
		towerHpRatio = towerSeen and tower:GetHealth() / math.max(1, tower:GetMaxHealth()) or nil,
		ourHits = ourHits1s,
		glyphLeft = glyphLeft,
		lastHitExpired = hold.lastHitUntil ~= nil and now > hold.lastHitUntil,
		-- Our heroes attacking the tower now, this bot among them or not (PushRules.FinishNoRealHits, game 131 fix).
		hitting = hitting,
		selfHitting = towerSeen and bot:GetAttackTarget() == tower,
		-- PushRules.FinishHitsWait (live game 213 30:00).
		sinceGo = now - hold.goAt,
		hitFor = hold.hitFor,
		-- PushRules.FinishGraceAge and PushRules.FinishTankAlone (#87 item 149).
		reachAge = hold.reachAt ~= nil and (now - hold.reachAt - ((hold.paused or 0) - hold.reachPaused)) or false,
		alliesWalkingIn = alliesWalkingIn,
		walkInSecs = walkInSecs,
		tankKeptFor = hold.tankKeptAt ~= nil and now - hold.tankKeptAt or nil,
		-- PushRules.FinishHold's tanking drop and the keep line (#87 game 244 fix).
		deflectYield = deflectYield,
		alliesInReach = alliesInReach,
	}
	local keep, why, overrode = PushRules.FinishHold(finishInputs)
	-- The override's deadline: its first window on this hold, plus slack (PushRules.FINISH_LAST_HIT_SLACK).
	if why == "last-hit" and hold.lastHitUntil == nil then
		hold.lastHitUntil = now + glyphLeft + PushRules.FINISH_LAST_HIT_SECONDS + PushRules.FINISH_LAST_HIT_SLACK
	end
	if keep then
		Push.LogFinishOver(bot, hold, finishInputs, why, now)
		-- A lone tank kept for the allies walking in: the keep's clock (PushRules.FINISH_TANK_KEEP_SECONDS) runs from
		-- here.
		local keepWhy = PushRules.FinishKeepWhy(finishInputs, why)
		if keepWhy == "allies-coming" then
			hold.tankKeptAt = hold.tankKeptAt or now
		end
		Push.LogFinishKeep(bot, hold, finishInputs, keepWhy, now, reachDist)
	end
	if not keep then
		bot._finishHold = nil
		bot._finishHoldActiveAt = nil
		-- A hold that dropped while staying was safe (alone, tanking, slow) may re-arm on its tower past the lane gates
		-- for a few seconds (Push.FinishGateExempt, game 106 fix A.1); any other drop ends that.
		if not PushRules.FinishReArmAfter(why) then
			bot._finishReArm = nil
		end
		-- No new finish on this tower for a few seconds after a drop for enemies or low HP (PushRules.FinishBlockSeconds;
		-- FinishTower reads it).
		local blockSeconds = PushRules.FinishBlockSeconds(why)
		if blockSeconds > 0 then
			bot._finishBlock = { tower = tower, untilAt = now + blockSeconds, why = why, logged = false }
		end
		-- A stronger team or the enemies' damage: the push stays down for a few seconds on every lane
		-- (FinishDropOutDesire, game 105 fix A.2).
		if PushRules.FinishDropOut(why) then
			bot._finishDropOutUntil = now + PushRules.FINISH_DROP_OUT_SECONDS
			bot._finishDropOutWhy = why
			bot._finishDropOutLogged = false
		end
		if why == "tanking" or why == "tank-alone" then
			-- Out of the tower's reach: the laning mode's tower exit walks there for 1.5s (#71,
			-- mode_laning_generic.lua TowerExit).
			local okRange, range = pcall(function()
				return tower:GetAttackRange()
			end)
			local reach = (okRange and type(range) == "number" and range > 0) and range or 700
			bot._towerExitTo = Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), reach + 350)
			bot._towerExitUntil = now + 1.5
		end
		-- FinishTower arms a new hold on the next think while the tower still qualifies, so the same drop came every
		-- think (game 074 t=1308-1325: 88 lines of finish-drop why=glyph). Printed when the reason or the tower changes,
		-- or 10s after the last one.
		local dropKey = tostring(why) .. "|" .. tostring(tower)
		local repeated = why ~= "fell" and bot._finishDropKey == dropKey and now < (bot._finishDropLogAt or -999)
		bot._finishDropKey, bot._finishDropLogAt = dropKey, repeated and bot._finishDropLogAt or now + 10
		if not repeated and not Fu.IsMeepoClone(bot) then
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s %s why=%s lane=%s held=%.0f allies=%d enemies=%d dmg5s=%d towerHp=%d hp=%.2f coming=%d nwLead=%d enemyDmg5s=%d real=%s aegisFoe=%s ourHits1s=%s glyphLeft=%.1f hitting=%s reach=%s walkIn=%s inReach=%s yield=%s",
					now,
					ShortHeroName(bot),
					why == "fell" and "finish-done"
						or (why == "no-real-hits" or why == "tank-alone") and "finish-hold-skip"
						or "finish-drop",
					why,
					tostring(lane),
					now - hold.start,
					allies,
					enemiesNear,
					math.floor(damage5s),
					towerSeen and tower:GetHealth() or 0,
					Fu.GetHP(bot),
					enemiesComing,
					math.floor(nwLead),
					math.floor(enemyDamage5s),
					real5s ~= nil and tostring(math.floor(real5s)) or "-",
					enemyAegis and "likely" or "no",
					ourHits1s ~= nil and tostring(math.floor(ourHits1s)) or "-",
					glyphLeft,
					tostring(hitting or "-"),
					type(finishInputs.reachAge) == "number" and string.format("%.1f", finishInputs.reachAge) or "-",
					tostring(alliesWalkingIn or "-"),
					tostring(alliesInReach or "-"),
					tostring(yieldWhy or "-")
				)
			)
		end
		return desire
	end
	-- The last hit kept a hold that would have dropped (game 119 fix V). Printed when it starts on this hold or the
	-- overridden reason changes, at most every 3s.
	if why == "last-hit" and not Fu.IsMeepoClone(bot) then
		if hold.lastHitOver ~= overrode or now >= (hold.lastHitLogAt or -999) then
			hold.lastHitOver = overrode
			hold.lastHitLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s finish-hold why=last-hit over=%s lane=%s towerHp=%d ourHits1s=%d glyphLeft=%.1f hp=%.2f health=%d enemyDmg5s=%d towerDmg5s=%d coming=%d",
					now,
					ShortHeroName(bot),
					tostring(overrode),
					tostring(lane),
					towerSeen and tower:GetHealth() or 0,
					math.floor(ourHits1s or 0),
					glyphLeft,
					Fu.GetHP(bot),
					bot:GetHealth(),
					math.floor(enemyDamage5s),
					math.floor(towerDamage5s),
					enemiesComing
				)
			)
		end
	end
	bot._finishHoldActiveAt = now
	bot._finishTowerAt = now
	bot._finishReArm = { tower = tower, lane = lane, untilAt = now + PushRules.FINISH_REARM_SECONDS }
	-- No TP away while it holds (game 072: a creep-only defend TP took Wyvern off a 970 HP tower). Read by the TP rule
	-- wrapper in ability_item_usage_generic.lua.
	bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 2)
	if desire < 0.9 then
		if now >= (bot._finishHoldLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._finishHoldLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s finish-hold why=gate:%s lane=%s desire=%.2f->0.90 dmg5s=%d towerHp=%d allies=%d real=%s nwLead=%d",
					now,
					ShortHeroName(bot),
					tostring(bot._pushGate or "cap"),
					tostring(lane),
					desire,
					math.floor(damage5s),
					tower:GetHealth(),
					allies,
					real5s ~= nil and tostring(math.floor(real5s)) or "-",
					math.floor(nwLead)
				)
			)
		end
		desire = 0.9
	end
	return desire
end
-- After a finish-drop why=stronger or why=outdamaged (PushRules.FinishDropOut, #12 game 105 fix A.2: the dropped bots
-- stayed in push mode at the tower; Dire's TA, Zeus and Spirit Breaker died at 20:50-21:05 after their drops, Huskar
-- in push_mid at hp 0.14 13s after his t=1361 drop) the push desire stays under PushRules.FINISH_DROP_OUT_CAP for
-- PushRules.FINISH_DROP_OUT_SECONDS on every lane, so the bot leaves the tower's fight. Line (once per drop):
-- [SHy-PUSH] finish-drop-out why= lane= desire= left= hp=. Printed also when the desire is already at or under the cap
-- (game 107 fix A.2: the line was lost when the gate had already set the push to 0, so a drop-out could not be told
-- from a missing one); then desire= shows the desire kept.
local function FinishDropOutDesire(bot, lane, desire)
	local now = DotaTime()
	if now >= (bot._finishDropOutUntil or -999) then
		return desire
	end
	local capped = math.min(desire, PushRules.FINISH_DROP_OUT_CAP)
	if not bot._finishDropOutLogged and not Fu.IsMeepoClone(bot) then
		bot._finishDropOutLogged = true
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s finish-drop-out why=%s lane=%s desire=%.2f->%.2f left=%.1f hp=%.2f",
				now,
				ShortHeroName(bot),
				tostring(bot._finishDropOutWhy),
				tostring(lane),
				desire,
				capped,
				bot._finishDropOutUntil - now,
				Fu.GetHP(bot)
			)
		)
	end
	return capped
end
-- Backdoor protection alone (not the Glyph): Push.HasBackdoorProtect counts both.
function Push.HasBackdoorOnly(building)
	return building:HasModifier("modifier_backdoor_protection")
		or building:HasModifier("modifier_backdoor_protection_in_base")
		or building:HasModifier("modifier_backdoor_protection_active")
end
-- Glyph wait (#12, maintainer, live game 074 2026-11-23: "bots are running away from t1 when glyph is active". Game 074
-- t=1308-1325: Alchemist and Largo stepped back from Dire's bottom T1 at 106 HP through two save Glyphs). While an
-- enemy tower within 1600 has the Glyph, PushThink keeps the bot at it, just outside its range at every tier
-- (PushRules.GlyphWait; game 078 dropped the tier 1 "stay": "standing still is bad. enemy could easily land disables
-- or setup team fight to standstill heroes"), hitting creeps and heroes outside the tower's range, and the finish hold
-- resumes when the Glyph ends. The exception (#87, maintainer, live game 2026-12-19): at a tier 1 with our wave bigger
-- than theirs the bot stays in the tower's area and keeps attacking (Push.GlyphStayThink, mode=stay).
-- The edge is an arc centred on the lane back toward our side. With nothing to hit the bot never stands still: it
-- side-steps along the edge every 0.5-1s, alternating, at least 300 from the other waiting allies, on passable ground
-- (PushRules.GlyphSideStep), and steps further back (up to the tower's reach + 500) while an enemy hero it can't hit
-- is within 800 or a hero, creep or tower hit it in the last second. Inside the reach it walks out to passable exit
-- points (PushRules.GlyphExitPoints: its own bearing near the lane, straight back along the lane, the lane path;
-- lane-back first once the tower hits it) and takes the next one when it gains nothing for 1s (games 089 and 091: one
-- order into the trees beside the lane).
-- On the lane (#402, maintainer, sparring game 27:00 at Dire's top T2: "they should back off to the left (according to
-- lane direction, away from dire base and the tower line) instead of southwest into the trees"): when the tower stands
-- on the pushed lane (GlyphLanePath), every spot of the wait is on the lane path back toward our side, at most
-- GlyphLaneRules.LATERAL_MAX (150) to its side: the bots take the slots of a fixed dice-five on the lane (reach + 150
-- to + 390; #87 game 211 fix, Push.GlyphDiceSlot), walk there and hold, with no side-steps; the step-backs and the
-- clamp go to the lane spot at their distance, the exits drop points outside the corridor (own, the arc's sides), and
-- the tower's hit sends the bot to the lane point first (GlyphLaneRules.CorridorExits). Without a lane path (a
-- lane-done push on another lane's tower) the arc and its side-steps stay.
-- Lines (on change): [SHy-PUSH] glyph-wait lane= tower= mode= why= left= src= allies= enemies= creeps= dist= reach=,
-- glyph-wait-repath why=stalled|tower-hit from= to=, and glyph-end why= held= maxDist= holdMaxDist= (the farthest
-- from the tower after the first 2s, step-backs included) moves= (move goals given: out of range, side-steps,
-- step-backs) backs= (step-backs started) spread= (closest waiting ally on the thinks with nothing to hit after 2s;
-- -1 when nobody waited with it) reach= repaths= inReach= (seconds inside the tower's reach while the wait ran)
-- spot=lane|arc, then slotSpread= or bentSpread= (only when read: Push.GlyphSlotSpread). On the lane, once per bot
-- per wait: glyph-slot plain= slot= lat= depth= shift= gap= (gap: to the nearest other slot held then; left out when
-- none is).
local GLYPH_MODIFIER = "modifier_fountain_glyph"
local GLYPH_THREAT_RADIUS = 800
local GLYPH_BACK_STEP = 300
local GLYPH_BACK_MAX = 500
-- A Glyph wait not run for longer than this (seconds) was left in between (GlyphWaitThink gaps=).
Push.GLYPH_GAP = 0.5
-- Seconds into a Glyph wait before the dice slots are picked (#87, Push.GlyphDiceSlot).
Push.GLYPH_PICK_DELAY = 0.3
local function IsStandingTower(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive() and unit:CanBeSeen()
end
-- The tower's reach for this bot: attack range (700 for every tower, npc_units.txt 7.42; GetAttackRange read under
-- pcall like the backdoor wait) plus both hulls. Games 069-074 printed 852-868 for it (wait-outside-tower range=).
local function TowerReach(bot, tower)
	local okRange, rawRange = pcall(function()
		return tower:GetAttackRange()
	end)
	local baseRange = (okRange and type(rawRange) == "number" and rawRange > 0) and rawRange or 700
	return baseRange + tower:GetBoundingRadius() + bot:GetBoundingRadius()
end
-- The Glyph's remaining seconds from the modifier, or nil when the API gives none (unverified on enemy buildings).
local function GlyphRemaining(tower)
	local okIdx, idx = pcall(function()
		return tower:GetModifierByName(GLYPH_MODIFIER)
	end)
	if okIdx and type(idx) == "number" and idx >= 0 then
		local okDur, dur = pcall(function()
			return tower:GetModifierRemainingDuration(idx)
		end)
		if okDur and type(dur) == "number" then
			return dur
		end
	end
	return nil
end
-- For FinishHoldDesire (defined above this local): the finish hold's last-hit rule reads the Glyph's time left.
Push.GlyphRemaining = GlyphRemaining
-- The off= field of the Glyph lines: "-" while the bot stayed in a push mode for the whole wait, else the last other
-- mode it was in (BOT_MODE_* number) and how many seconds ago, e.g. "4@1.2".
function Push.GlyphOffText(wait, now)
	if wait == nil or wait.offMode == nil then
		return "-"
	end
	return string.format("%s@%.1f", tostring(wait.offMode), (now or 0) - (wait.offAt or 0))
end
local function GlyphWaitEnd(bot, why)
	local wait = bot._glyphWait
	bot._glyphWait = nil
	if wait == nil or Fu.IsMeepoClone(bot) then
		return
	end
	-- #87: a stay that lasted to the wait's end (glyph-stay-end why=glyph-ended|glyph-fell|glyph-left|...).
	if wait.stayStart ~= nil and not wait.stayOff then
		wait.stayOff = true
		Push.GlyphStayEnd(bot, wait, "glyph-" .. why, Fu.GetHP(bot))
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s glyph-end why=%s lane=%s tower=%s held=%.1f mode=%s allies=%d enemies=%d creeps=%d maxDist=%d holdMaxDist=%d moves=%d backs=%d spread=%d reach=%d repaths=%d edge=%d gaps=%d off=%s inReach=%.1f spot=%s%s",
			DotaTime(),
			ShortHeroName(bot),
			why,
			tostring(wait.lane),
			wait.name,
			(wait.seenAt or wait.start) - wait.start,
			tostring(wait.mode),
			wait.allies or 0,
			wait.enemies or 0,
			wait.creeps or 0,
			math.floor(wait.maxDist or 0),
			math.floor(wait.holdMaxDist or 0),
			wait.moves or 0,
			wait.backs or 0,
			wait.spread ~= nil and math.floor(wait.spread) or -1,
			math.floor(wait.reach or 0),
			wait.repaths or 0,
			wait.edgeSlot or 0,
			wait.gaps or 0,
			Push.GlyphOffText(wait, DotaTime()),
			wait.inReach or 0,
			wait.lanePath ~= nil and "lane" or "arc",
			(wait.slotSpread ~= nil and string.format(" slotSpread=%d", math.floor(wait.slotSpread)) or "")
				.. (wait.bentSpread ~= nil and string.format(" bentSpread=%d", math.floor(wait.bentSpread)) or "")
		)
	)
end
-- Once per think from Push.GetPushDesire: ends the episode when the Glyph is gone, the tower fell, or PushThink has not
-- run it for 2s (the bot left push mode or died).
local function GlyphWaitTick(bot)
	local wait = bot._glyphWait
	if wait == nil then
		return
	end
	-- The mode the bot was in when it was not in a push mode during the wait (#12 items 42 / 105, game 102 t=1778: Death
	-- Prophet clamped at 1396, then read 1456): printed on glyph-wait-clamp and glyph-end as off=.
	local activeMode = bot:GetActiveMode()
	if
		activeMode ~= BotMode.PushTowerTop
		and activeMode ~= BotMode.PushTowerMid
		and activeMode ~= BotMode.PushTowerBot
	then
		wait.offMode, wait.offAt = activeMode, DotaTime()
	end
	-- "fell" only for a tower that is gone (#12, game 087 24:16: `glyph-end why=fell` for the Radiant mid T3, which fell
	-- at 32:47; IsStandingTower also needs it seen). A standing tower out of sight is lost-sight.
	local tower = wait.tower
	if tower == nil or tower:IsNull() or not tower:IsAlive() then
		GlyphWaitEnd(bot, "fell")
	elseif not tower:CanBeSeen() then
		GlyphWaitEnd(bot, "lost-sight")
	elseif not tower:HasModifier(GLYPH_MODIFIER) then
		GlyphWaitEnd(bot, "ended")
	elseif DotaTime() - (wait.seenAt or -999) > 2 then
		GlyphWaitEnd(bot, "left")
	end
end
-- The centre of the edge arc: the unit vector from the tower back along the lane toward our side (the lane point 4% of
-- the lane either way that is nearer our fountain). Falls back to the direction of our fountain. Not turned by the
-- bot's slot (cursor review fix A.1): the arc, the exits and the back-step all use this axis; the slot only picks the
-- first spot on the edge (PushRules.GlyphSlotGoal), so five bots do not share one edge point (game 092 t=1324:
-- spread=54). Returns x, y, slot.
local function GlyphBotSlot(bot)
	for i = 1, 5 do
		if GetTeamMember(i) == bot then
			return i
		end
	end
	return 3
end
local function GlyphEdgeDirection(tower, lane, bot)
	local towerLocation = tower:GetLocation()
	local fountain = Fu.GetTeamFountain()
	local point = fountain
	local ok, amount = pcall(function()
		return GetAmountAlongLane(lane, towerLocation).amount
	end)
	if ok and type(amount) == "number" then
		local before = GetLocationAlongLane(lane, math.max(0, amount - 0.04))
		local after = GetLocationAlongLane(lane, math.min(1, amount + 0.04))
		if before ~= nil and after ~= nil then
			point = Fu.GetLocationToLocationDistance(before, fountain)
						<= Fu.GetLocationToLocationDistance(after, fountain)
					and before
				or after
		end
	end
	local x, y = point.x - towerLocation.x, point.y - towerLocation.y
	local length = math.sqrt(x * x + y * y)
	if length < 100 then
		x, y = fountain.x - towerLocation.x, fountain.y - towerLocation.y
		length = math.max(1, math.sqrt(x * x + y * y))
	end
	return x / length, y / length, GlyphBotSlot(bot)
end
-- A point on the lane path toward our side at least `radius` from the tower (the lane itself is walkable: an exit the
-- trees beside the lane can't block), or nil. Steps 1% of the lane at a time, up to 25%. The push can be on another
-- lane than the tower's (a lane-done push on another lane's building): a first point farther than radius + 500, or not
-- on our side of the tower (bx, by: GlyphEdgeDirection), is no lane point for this tower.
local function GlyphLanePoint(tower, lane, radius, bx, by)
	local towerLocation = tower:GetLocation()
	local ok, amount = pcall(function()
		return GetAmountAlongLane(lane, towerLocation).amount
	end)
	if not ok or type(amount) ~= "number" then
		return nil
	end
	local fountain = Fu.GetTeamFountain()
	local before = GetLocationAlongLane(lane, math.max(0, amount - 0.04))
	local after = GetLocationAlongLane(lane, math.min(1, amount + 0.04))
	if before == nil or after == nil then
		return nil
	end
	local way = Fu.GetLocationToLocationDistance(before, fountain) <= Fu.GetLocationToLocationDistance(after, fountain)
			and -1
		or 1
	for i = 1, 25 do
		local along = amount + way * 0.01 * i
		if along < 0 or along > 1 then
			return nil
		end
		local point = GetLocationAlongLane(lane, along)
		local distance = point ~= nil and GetUnitToLocationDistance(tower, point) or 0
		if distance >= radius then
			local ourSide = (point.x - towerLocation.x) * bx + (point.y - towerLocation.y) * by > 0
			if distance <= radius + 500 and ourSide then
				return { x = point.x, y = point.y }
			end
			return nil
		end
	end
	return nil
end
-- The lane path from the tower's own spot on the lane back toward our side (#402), 1% of the lane per point, until a
-- point is `far` from the tower (at most 30 points): the frame of the wait's spots (GlyphLaneRules). nil when the tower
-- is not on this lane, by GlyphLanePoint's rule: the path's first point past reach + 100 must be within reach + 600
-- and on our side of the tower (bx, by).
local function GlyphLanePath(tower, lane, reach, far, bx, by)
	if GlyphLanePoint(tower, lane, reach + 100, bx, by) == nil then
		return nil
	end
	local towerLocation = tower:GetLocation()
	local ok, amount = pcall(function()
		return GetAmountAlongLane(lane, towerLocation).amount
	end)
	if not ok or type(amount) ~= "number" then
		return nil
	end
	local fountain = Fu.GetTeamFountain()
	local before = GetLocationAlongLane(lane, math.max(0, amount - 0.04))
	local after = GetLocationAlongLane(lane, math.min(1, amount + 0.04))
	local start = GetLocationAlongLane(lane, amount)
	if before == nil or after == nil or start == nil then
		return nil
	end
	local way = Fu.GetLocationToLocationDistance(before, fountain) <= Fu.GetLocationToLocationDistance(after, fountain)
			and -1
		or 1
	local path = { { x = start.x, y = start.y } }
	for i = 1, 30 do
		local along = amount + way * 0.01 * i
		if along < 0 or along > 1 then
			break
		end
		local point = GetLocationAlongLane(lane, along)
		if point == nil then
			break
		end
		path[#path + 1] = { x = point.x, y = point.y }
		if GetUnitToLocationDistance(tower, point) >= far then
			break
		end
	end
	if #path < 2 then
		return nil
	end
	return path
end
-- A spot `along` from the tower on the wait's lane path, `lat` to its side, as a Vector at the bot's height; nil past
-- the path's end.
local function GlyphLaneSpot(wait, towerLocation, along, lat, z)
	local x, y = GlyphLaneRules.Spot(wait.lanePath, towerLocation.x, towerLocation.y, along, lat)
	if x == nil then
		return nil
	end
	return Vector(x, y, z)
end
-- Where the other bots waiting at the same tower stand, or walk to (their move goal): { x =, y = } each.
local function GlyphWaitingAllies(bot, tower, now)
	local points, here = {}, {}
	for i = 1, 5 do
		local member = GetTeamMember(i)
		local wait = member ~= nil and member ~= bot and member._glyphWait or nil
		if
			wait ~= nil
			and wait.tower == tower
			and now - (wait.seenAt or -999) <= 0.5
			and Fu.IsValidHero(member)
			and member:IsAlive()
		then
			local location = member:GetLocation()
			here[#here + 1] = { x = location.x, y = location.y }
			local goal = wait.goal or location
			points[#points + 1] = { x = goal.x, y = goal.y }
		end
	end
	return points, here
end
-- The tier 1 Glyph "stay" (#87, maintainer, live game 2026-12-19; PushRules.GlyphWait). Lines:
-- [SHy-PUSH] glyph-stay-step act=hero|creeps|tower|hold (on change, at most once a second) and glyph-stay-end (once per
-- stay). Glyphed creeps and the glyphed tower are targetable but take no damage (game files,
-- DOTA_Tooltip_modifier_fountain_glyph_Description "Impervious to damage"), so the bot attacks them and its first
-- damaging hit lands when the creeps' 3s end. Spells stay off them: the cast checks' Fu.CanBeAttacked and
-- Fu.HasForbiddenModifier refuse a non-hero with modifier_fountain_glyph, and only attack orders are given here.
-- Our heroes' time to kill `target` (their 2s damage estimate within 1200 of it) and this bot's time to die to the
-- tower (when `underTower`: its attack after our armour, per second) and the enemy heroes within 1200 of the target.
-- Either may be nil (no estimate).
function Push.GlyphStayFightTimes(bot, tower, target, underTower)
	local targetLoc = target:GetLocation()
	local damage2s = 0
	for _, ally in ipairs(Fu.GetAlliesNearLoc(targetLoc, 1200) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local ok, estimate = pcall(function()
				return ally:GetEstimatedDamageToTarget(true, target, 2.0, DAMAGE_TYPE_ALL)
			end)
			if ok and type(estimate) == "number" and estimate > 0 then
				damage2s = damage2s + estimate
			end
		end
	end
	local killSeconds = damage2s > 0 and target:GetHealth() / (damage2s / 2) or nil
	local dps = 0
	if underTower then
		local okTower, towerDps = pcall(function()
			return bot:GetActualIncomingDamage(tower:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
				/ math.max(0.5, tower:GetSecondsPerAttack())
		end)
		if not okTower or type(towerDps) ~= "number" then
			return killSeconds, nil
		end
		dps = towerDps
	end
	for _, enemy in ipairs(Fu.GetEnemiesNearLoc(targetLoc, 1200) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local ok, estimate = pcall(function()
				return enemy:GetEstimatedDamageToTarget(true, bot, 2.0, DAMAGE_TYPE_ALL)
			end)
			if ok and type(estimate) == "number" and estimate > 0 then
				dps = dps + estimate / 2
			end
		end
	end
	local dieSeconds = dps > 0 and bot:GetHealth() / dps or math.huge
	return killSeconds, dieSeconds
end
-- glyph-stay-end: why (a PushRules.GlyphStayBlock reason, the wait's back reason, or glyph-<why> when the wait ended),
-- held (seconds) and hpLost (share of max HP) from the stay's start to its last think (wait.stayLastAt, stayLastHp),
-- hp (now), the waves, the acts taken (thinks), and swings: the thinks the bot's attack target was a unit that still had
-- the Glyph (proof that it swings at damage-immune units).
-- hurt: the most HP lost to anything but the tower in 2s during the stay (why=hurt from 0.15, PushRules.GlyphStayHurt);
-- holdDist: the bot's distance from the tower at its last hold think (-1: none; the hold spot is past the reach + 100).
-- after: seconds from the stay's last think to this line. GlyphWaitTick sees a bot that left the push up to 2s late, and
-- what happens to it by then is not the stay's (game 246 t=1540-1542: Keeper of the Light had one stay think, was hit in
-- team_roam and outpost mode, and the line said held=2.2 hpLost=0.40).
function Push.GlyphStayEnd(bot, wait, why, hp)
	if Fu.IsMeepoClone(bot) then
		return
	end
	local acts = wait.stayActs or {}
	local now = DotaTime()
	local lastAt, lastHp = wait.stayLastAt or now, wait.stayLastHp or hp or 0
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s glyph-stay-end why=%s tower=%s held=%.1f hpLost=%.2f hp=%.2f ours=%s theirs=%s hero=%d creeps=%d tower=%d hold=%d swings=%d hurt=%.2f holdDist=%d after=%.1f",
			now,
			ShortHeroName(bot),
			tostring(why),
			tostring(wait.name),
			lastAt - (wait.stayStart or lastAt),
			math.max(0, (wait.stayHp or lastHp) - lastHp),
			hp or 0,
			tostring(wait.stayOurs),
			tostring(wait.stayTheirs),
			acts.hero or 0,
			acts.creeps or 0,
			acts.tower or 0,
			acts.hold or 0,
			wait.staySwings or 0,
			wait.stayHurt or 0,
			math.floor(wait.stayHoldDist or -1),
			now - lastAt
		)
	)
end
-- One think of the stay. s: now, reach, hp, allies, enemies, hero / heroDist (the lowest-HP attackable enemy hero
-- within GLYPH_FIGHT_REACH of the bot, or nil), ours (our wave: x, y summed, n). Always gives an order: returns true.
function Push.GlyphStayThink(bot, wait, tower, s)
	local now = s.now
	local left = PushRules.GlyphLeft(GlyphRemaining(tower), now - wait.start)
	local secs = math.max(0, PushRules.GLYPH_STRUCTURE_SECONDS - left)
	-- The Glyph does not cover heroes. Under the tower's reach (the bot or the hero) the tower's shots count.
	local fight, fightWhy = false, "no-hero"
	local hero = s.hero
	if hero ~= nil then
		local underTower = GetUnitToUnitDistance(bot, tower) <= s.reach or GetUnitToUnitDistance(hero, tower) <= s.reach
		local killSeconds, dieSeconds = Push.GlyphStayFightTimes(bot, tower, hero, underTower)
		fight, fightWhy = PushRules.GlyphStayFight({
			hp = s.hp,
			allies = s.allies,
			enemies = s.enemies,
			targetDist = s.heroDist,
			underTower = underTower,
			killSeconds = killSeconds,
			dieSeconds = dieSeconds,
		})
	end
	-- The enemy lane creeps at the tower, lowest HP first, glyphed ones too (targetable, no damage for 3s); not past
	-- the bot's attack range + 300 (no chase).
	local creep, creepHealth = nil, math.huge
	local attackRange = bot:GetAttackRange()
	for _, enemyCreep in ipairs(bot:GetNearbyLaneCreeps(math.min(attackRange + 300, 1600), true) or {}) do
		if
			Fu.IsValid(enemyCreep)
			and not enemyCreep:IsAttackImmune()
			and GetUnitToUnitDistance(enemyCreep, tower) <= PushRules.GLYPH_STAY_WAVE_RADIUS
			and enemyCreep:GetHealth() < creepHealth
		then
			creep, creepHealth = enemyCreep, enemyCreep:GetHealth()
		end
	end
	local act = PushRules.GlyphStayStep({
		fight = fight,
		creep = creep ~= nil,
		secs = secs,
		tower = tower:CanBeSeen() and not tower:IsAttackImmune(),
	})
	-- Usage.LeaveGlyphedTower (item think) leaves a bot above 50% HP alone while this stamp is ahead, so a switch to
	-- Valve's attack mode does not walk it out.
	bot._glyphFightUntil = now + math.max(1, left)
	wait.stayActs = wait.stayActs or { hold = 0, creeps = 0, hero = 0, tower = 0 }
	wait.stayActs[act] = (wait.stayActs[act] or 0) + 1
	wait.stayLastAct = act
	local unit = act == "hero" and hero or act == "creeps" and creep or act == "tower" and tower or nil
	-- The swing check: the attack target the engine reports is the ordered unit and it still has the Glyph.
	if unit ~= nil and act ~= "hero" and unit:HasModifier(GLYPH_MODIFIER) then
		local okTarget, attacking = pcall(function()
			return bot:GetAttackTarget()
		end)
		if okTarget and attacking == unit then
			wait.staySwings = (wait.staySwings or 0) + 1
		end
	end
	if (act ~= wait.stayAct or unit ~= wait.stayUnit) and now >= (wait.stayLogAt or -999) then
		wait.stayAct, wait.stayUnit, wait.stayLogAt = act, unit, now + 1
		if not Fu.IsMeepoClone(bot) then
			local targetName, immune = "-", "-"
			if unit ~= nil then
				targetName = unit:IsHero() and ShortHeroName(unit) or (string.gsub(unit:GetUnitName(), "npc_dota_", ""))
				immune = act ~= "hero" and unit:HasModifier(GLYPH_MODIFIER) and "yes" or "no"
			end
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s glyph-stay-step act=%s why=%s tower=%s secs=%.1f immune=%s target=%s dist=%d reach=%d hp=%.2f allies=%d enemies=%d ours=%s theirs=%s",
					now,
					ShortHeroName(bot),
					act,
					fightWhy,
					wait.name,
					secs,
					immune,
					targetName,
					math.floor(GetUnitToUnitDistance(bot, tower)),
					math.floor(s.reach),
					s.hp,
					s.allies,
					s.enemies,
					tostring(wait.stayOurs),
					tostring(wait.stayTheirs)
				)
			)
		end
	end
	if unit ~= nil then
		wait.goal = nil
		bot:Action_AttackUnit(unit, true)
		return true
	end
	-- Nothing to attack: a short re-position behind our creep line (away from the tower) about once a second, a new
	-- spot 150-250 behind it and 100-200 to the other side each time, so no disable lands on a still hero. Never inside
	-- the tower's reach: at least its reach + GLYPH_STAY_HOLD_MARGIN from it (#87 game 244 fix,
	-- PushRules.GlyphStayHoldPoint).
	local botLocation = bot:GetLocation()
	local holdMin = s.reach + PushRules.GLYPH_STAY_HOLD_MARGIN
	wait.stayHoldDist = GetUnitToUnitDistance(bot, tower)
	if
		wait.stayGoal == nil
		or now >= (wait.stayStepAt or -999)
		or GetUnitToLocationDistance(bot, wait.stayGoal) < 50
	then
		local towerLocation = tower:GetLocation()
		local ours = s.ours
		local cx, cy = botLocation.x, botLocation.y
		if ours ~= nil and (ours.n or 0) > 0 then
			cx, cy = ours.x / ours.n, ours.y / ours.n
		end
		-- The lane axis toward our side, kept apart from wait.baseX (the edge wait builds its lane frame when that is
		-- unset).
		if wait.stayBaseX == nil then
			wait.stayBaseX, wait.stayBaseY = GlyphEdgeDirection(tower, wait.lane, bot)
		end
		local bx, by = wait.stayBaseX, wait.stayBaseY
		wait.staySide = -(wait.staySide or 1)
		local x, y = PushRules.GlyphStayHoldPoint(
			towerLocation.x,
			towerLocation.y,
			cx,
			cy,
			bx,
			by,
			RandomFloat(150, 250),
			wait.staySide * RandomFloat(100, 200),
			holdMin
		)
		local goal = Vector(x, y, botLocation.z)
		if not IsLocationPassable(goal) then
			-- The other side, then straight behind the creeps.
			x, y = PushRules.GlyphStayHoldPoint(
				towerLocation.x,
				towerLocation.y,
				cx,
				cy,
				bx,
				by,
				200,
				-wait.staySide * 150,
				holdMin
			)
			goal = Vector(x, y, botLocation.z)
			if not IsLocationPassable(goal) then
				x, y = PushRules.GlyphStayHoldPoint(towerLocation.x, towerLocation.y, cx, cy, bx, by, 200, 0, holdMin)
				goal = Vector(x, y, botLocation.z)
			end
		end
		wait.stayGoal, wait.stayStepAt = goal, now + RandomFloat(0.8, 1.2)
	end
	wait.goal = wait.stayGoal
	bot:Action_MoveToLocation(wait.stayGoal)
	return true
end
-- #87 (game 211 fix, maintainer 2026-12-20): the dice-five slot of this bot in a Glyph wait on the lane
-- (GlyphLaneRules.DiceSlots / AssignSlots). The first bot to pick works out the five spots for the tower once (each
-- spot checked for walkable ground once, the middle's creep shift read once from our creeps then) and gives a slot to
-- every bot then waiting at that tower out of the stay (its own wait seen in the last 0.5s); a bot that joins later
-- takes the lowest free slot, and nobody changes slot while the wait lasts. The plan lives on the waits
-- (wait.dicePlan), so it ends with them. Returns wait.dice: { index =, lat =, depth =, along =, shift =, spot = } or
-- { none = true } (no slot free: holds where it stands).
function Push.GlyphDiceSlot(bot, wait, tower, towerLocation, reach, z, now)
	if wait.dice ~= nil then
		return wait.dice
	end
	local function liveWait(member)
		local memberWait = member ~= nil and member._glyphWait or nil
		if
			memberWait ~= nil
			and memberWait.tower == tower
			and now - (memberWait.seenAt or -999) <= 0.5
			and member:IsAlive()
		then
			return memberWait
		end
		return nil
	end
	local plan, members = nil, {}
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot then
			members[#members + 1] = member
		end
	end
	members[#members + 1] = bot
	for _, member in ipairs(members) do
		local memberWait = liveWait(member)
		if plan == nil and memberWait ~= nil and memberWait.dicePlan ~= nil then
			plan = memberWait.dicePlan
		end
	end
	if plan == nil then
		local creeps = {}
		local okList, allied = pcall(GetUnitList, UNIT_LIST_ALLIED_CREEPS)
		for _, creep in ipairs(okList and allied or {}) do
			if Fu.IsValid(creep) and creep:IsAlive() and GetUnitToUnitDistance(creep, tower) <= reach + 900 then
				local location = creep:GetLocation()
				creeps[#creeps + 1] = { x = location.x, y = location.y }
			end
		end
		plan = {
			tower = tower,
			reach = reach,
			owner = {},
			slots = GlyphLaneRules.DiceSlots({
				spot = function(lat, depth)
					return GlyphLaneRules.Spot(
						wait.lanePath,
						towerLocation.x,
						towerLocation.y,
						reach + GlyphLaneRules.WAIT_LINE + depth,
						lat
					)
				end,
				passable = function(x, y)
					return IsLocationPassable(Vector(x, y, z))
				end,
				creeps = creeps,
			}),
		}
	end
	-- Held slots: an owner whose wait still runs with this plan keeps its slot.
	local taken = {}
	for index, owner in pairs(plan.owner) do
		local ownerWait = liveWait(owner)
		if ownerWait ~= nil and ownerWait.dice ~= nil and ownerWait.dice.index == index then
			taken[index] = true
		else
			plan.owner[index] = nil
		end
	end
	-- The bots with no slot yet: this one, and every other one waiting at the tower on the lane, not in the stay and not
	-- backing off for low HP or numbers (mode=back; its lane frame set, or not worked out yet).
	local newBots, newWaits, input = {}, {}, {}
	for _, member in ipairs(members) do
		local memberWait = liveWait(member)
		if
			memberWait ~= nil
			and memberWait.dice == nil
			and (
				member == bot
				or (
					not memberWait.staying
					and memberWait.mode ~= "back"
					and (memberWait.lanePath ~= nil or memberWait.baseX == nil)
				)
			)
		then
			local location = member:GetLocation()
			newBots[#newBots + 1] = member
			newWaits[#newWaits + 1] = memberWait
			input[#input + 1] = {
				lat = GlyphLaneRules.Lateral(wait.lanePath, location.x, location.y) or 0,
				along = GetUnitToUnitDistance(member, tower),
			}
		end
	end
	local picks = GlyphLaneRules.AssignSlots({ slots = plan.slots, taken = taken, bots = input })
	for i, member in ipairs(newBots) do
		local index = picks[i]
		local memberWait = newWaits[i]
		memberWait.dicePlan = plan
		if index ~= nil then
			local slot = plan.slots[index]
			plan.owner[index] = member
			taken[index] = true
			memberWait.dice = {
				index = index,
				lat = slot.lat,
				depth = slot.depth,
				along = reach + GlyphLaneRules.WAIT_LINE + slot.depth,
				shift = slot.shift,
				moved = slot.moved,
				blocked = slot.blocked,
				spot = slot.x ~= nil and Vector(slot.x, slot.y, z) or nil,
			}
		else
			memberWait.dice = { none = true }
		end
	end
	-- The bot asking has a live wait (GlyphWaitThink set seenAt this think), so it got its pick above.
	return wait.dice or { none = true }
end
-- True when every slot held in the plan (and `index`) stands where the dice five puts it: no creep shift of the middle,
-- no move for unwalkable ground. Its gaps are then the pattern's own (about 192 at the least).
function Push.GlyphDicePlain(plan, index)
	if plan == nil then
		return false
	end
	local function plain(slot)
		return slot ~= nil and (slot.shift or 0) == 0 and not slot.moved and not slot.blocked
	end
	if index ~= nil and not plain(plan.slots[index]) then
		return false
	end
	for held in pairs(plan.owner) do
		if not plain(plan.slots[held]) then
			return false
		end
	end
	return true
end
-- The glyph-slot line, once per bot per wait (gap: to the nearest other slot held in the plan then; left out when no
-- other one is held, so `gap>=` rules read only real gaps; plain=yes: Push.GlyphDicePlain).
function Push.GlyphDiceLog(bot, wait, now)
	local dice = wait.dice
	if dice == nil or dice.logged or Fu.IsMeepoClone(bot) then
		return
	end
	dice.logged = true
	local plan = wait.dicePlan
	local gap = nil
	if dice.index ~= nil and plan ~= nil then
		local held = {}
		for index in pairs(plan.owner) do
			held[index] = true
		end
		gap = GlyphLaneRules.SlotGap(plan.slots, dice.index, held)
	end
	local count = 0
	for _ in pairs(plan ~= nil and plan.owner or {}) do
		count = count + 1
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s glyph-slot tower=%s plain=%s slot=%s lat=%d depth=%d shift=%d%s n=%d moved=%s blocked=%s",
			now,
			ShortHeroName(bot),
			wait.name,
			Push.GlyphDicePlain(plan, dice.index) and "yes" or "no",
			dice.index ~= nil and tostring(dice.index) or "none",
			math.floor(dice.lat or 0),
			math.floor(dice.depth or 0),
			dice.shift or 0,
			gap ~= nil and string.format(" gap=%d", math.floor(gap)) or "",
			count,
			dice.moved and "yes" or "no",
			dice.blocked and "yes" or "no"
		)
	)
end
-- Holding at a slot (#87): no move order. A move or attack order still running is stopped once (a hold after an
-- attack would otherwise follow the target into the reach); a cast or channel is left alone. The idle nudge
-- (global_overrides HandleIdleBotState: 5s idle walks the bot to its lane front, toward the tower) is reset while it
-- holds on purpose.
function Push.GlyphHold(bot, wait, spot)
	wait.goal = spot
	if bot._idleCheck ~= nil then
		bot._idleCheck.idleSince = 0
	end
	if bot:IsCastingAbility() or bot:IsChanneling() then
		return true
	end
	local action = bot:GetCurrentActionType()
	if
		action == BOT_ACTION_TYPE_MOVE_TO
		or action == BOT_ACTION_TYPE_MOVE_TO_DIRECTLY
		or action == BOT_ACTION_TYPE_ATTACK
		or action == BOT_ACTION_TYPE_ATTACKMOVE
	then
		bot:Action_ClearActions(true)
	end
	return true
end
-- The spread of the dice slots as it really stands (#87): while this bot holds at its slot, its distance to the nearest
-- other bot of the plan that holds at its own slot (within HOLD + 20), read only when at least two others do. The
-- latest reading is kept: wait.slotSpread when the held slots are the plain pattern (Push.GlyphDicePlain), else
-- wait.bentSpread (the middle moved for our creeps: its two near corners stand about 141 away by design; or a slot
-- moved off unwalkable ground). glyph-end prints the one read, and neither when nothing was read, so a rule on
-- slotSpread= sees only real readings of the plain pattern.
function Push.GlyphSlotSpread(bot, wait)
	local plan = wait.dicePlan
	if plan == nil then
		return
	end
	local nearest, holders = nil, 0
	for _, owner in pairs(plan.owner) do
		local ownerWait = owner ~= bot and owner._glyphWait or nil
		local ownerDice = ownerWait ~= nil and ownerWait.dicePlan == plan and ownerWait.dice or nil
		if
			ownerDice ~= nil
			and ownerDice.spot ~= nil
			and owner:IsAlive()
			and GetUnitToLocationDistance(owner, ownerDice.spot) <= GlyphLaneRules.HOLD + 20
		then
			holders = holders + 1
			local distance = GetUnitToUnitDistance(bot, owner)
			if nearest == nil or distance < nearest then
				nearest = distance
			end
		end
	end
	if holders < 2 then
		return
	end
	if Push.GlyphDicePlain(plan) then
		wait.slotSpread = nearest
	else
		wait.bentSpread = nearest
	end
end
-- Returns true when it gave the bot an order this think.
local function GlyphWaitThink(bot, lane)
	-- The Glyph covers every building of theirs: a wait starts only at a tower the bot is at (within 1200, the finish
	-- radius) or holds a finish on, and then follows that tower while it is within 1600.
	local tower = nil
	local wait = bot._glyphWait
	-- Stay on the tower this Glyph wait already chose. One Glyph covers every building, and the nearby-tower list
	-- order changed the wait six times for one T4 Glyph (game 092: glyph-end why=retarget six times).
	if
		wait ~= nil
		and IsStandingTower(wait.tower)
		and wait.tower:HasModifier(GLYPH_MODIFIER)
		and GetUnitToUnitDistance(bot, wait.tower) <= 1600
	then
		tower = wait.tower
		if not wait.stayLogged then
			local other = nil
			for _, nearbyTower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
				if
					nearbyTower ~= wait.tower
					and IsStandingTower(nearbyTower)
					and nearbyTower:HasModifier(GLYPH_MODIFIER)
				then
					other = nearbyTower
					break
				end
			end
			if other ~= nil then
				wait.stayLogged = true
				if not Fu.IsMeepoClone(bot) then
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s glyph-stay tower=%s ignored=%s",
							DotaTime(),
							ShortHeroName(bot),
							wait.name,
							string.gsub(other:GetUnitName(), "npc_dota_", "")
						)
					)
				end
			end
		end
	end
	if tower == nil then
		local hold = bot._finishHold
		for _, nearbyTower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
			if
				IsStandingTower(nearbyTower)
				and nearbyTower:HasModifier(GLYPH_MODIFIER)
				and (
					wait ~= nil and wait.tower == nearbyTower
					or hold ~= nil and hold.tower == nearbyTower
					or GetUnitToUnitDistance(bot, nearbyTower) <= 1200
				)
			then
				tower = nearbyTower
				break
			end
		end
	end
	if tower == nil then
		return false
	end
	local now = DotaTime()
	local towerLocation = tower:GetLocation()
	local reach = TowerReach(bot, tower)
	local distance = GetUnitToUnitDistance(bot, tower)
	-- Heroes at the tower (1200); the bot counts itself when it stands farther. Enemies: the larger of those at the
	-- tower and those within 1600 of the bot (PushThink's own count), so a flank counts too.
	local allies = distance > 1200 and 1 or 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(towerLocation, 1200) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			allies = allies + 1
		end
	end
	local enemies = math.max(
		#(Fu.GetEnemiesNearLoc(towerLocation, 1200) or {}),
		#(Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) or {})
	)
	local tier = PushRules.TowerTier(tower:GetUnitName()) or 1
	-- #87 stay: both waves within GLYPH_STAY_WAVE_RADIUS of a tier 1, by summed HP (PushRules.GlyphWaveBigger), and
	-- the centre of ours (the hold spot is behind it).
	local waveRadius = PushRules.GLYPH_STAY_WAVE_RADIUS
	local ours, theirs = { hp = 0, n = 0, x = 0, y = 0 }, { hp = 0, n = 0 }
	local creeps = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) then
			local toTower = GetUnitToUnitDistance(creep, tower)
			if toTower <= reach then
				creeps = creeps + 1
			end
			if tier == 1 and toTower <= waveRadius then
				local location = creep:GetLocation()
				ours.hp, ours.n = ours.hp + creep:GetHealth(), ours.n + 1
				ours.x, ours.y = ours.x + location.x, ours.y + location.y
			end
		end
	end
	local hp = Fu.GetHP(bot)
	-- The stay's reads that need this wait's history (a new wait, or one on another tower, has none yet).
	local sameWait = wait ~= nil and wait.tower == tower and wait or nil
	local stayHero, stayHeroDist, heroNear = nil, nil, false
	local towerOnMe, hpLost, hurt = false, 0, 0
	if tier == 1 then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
			if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= waveRadius then
				theirs.hp, theirs.n = theirs.hp + creep:GetHealth(), theirs.n + 1
			end
		end
		for _, enemy in ipairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), PushRules.GLYPH_FIGHT_REACH) or {}) do
			if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
				heroNear = true
				if Fu.CanBeAttacked(enemy) and (stayHero == nil or Fu.GetHP(enemy) < Fu.GetHP(stayHero)) then
					stayHero, stayHeroDist = enemy, GetUnitToUnitDistance(bot, enemy)
				end
			end
		end
		-- The tower on this bot for GLYPH_STAY_TOWER_SECONDS: the deflect (Usage.DeflectTowerAggro, which deflects
		-- at a T1 this bot stays at) had its chance.
		if sameWait ~= nil then
			local towerShoots = tower:GetAttackTarget() == bot
			if towerShoots then
				sameWait.towerOnSince = sameWait.towerOnSince or now
			else
				sameWait.towerOnSince = nil
			end
			-- The HP lost to anything but the tower in the last 2s (PushRules.GlyphStayHurt, #87 game 244 fix): sampled
			-- while the stay runs, at most every 0.2s.
			if sameWait.stayStart ~= nil and not sameWait.stayOff then
				local samples = sameWait.stayHpSamples or {}
				sameWait.stayHpSamples = samples
				local last = samples[#samples]
				if last == nil or now - last.t >= 0.2 then
					samples[#samples + 1] = { t = now, hp = hp, towerOn = towerShoots }
				end
				hurt = PushRules.GlyphStayHurt(samples, now)
				sameWait.stayHurt = math.max(sameWait.stayHurt or 0, hurt)
			end
			-- Not while it fights a hero under the tower: the tower turns on a hero who hits a hero there, and that fight
			-- already counted its shots (PushRules.GlyphStayFight's dieSeconds).
			towerOnMe = sameWait.towerOnSince ~= nil
				and now - sameWait.towerOnSince >= PushRules.GLYPH_STAY_TOWER_SECONDS
				and sameWait.stayLastAct ~= "hero"
			if sameWait.stayHp ~= nil then
				hpLost = math.max(0, sameWait.stayHp - hp)
			end
		end
	end
	local waitInput = {
		tier = tier,
		hp = hp,
		allies = allies,
		enemies = enemies,
		creeps = creeps,
		waveBigger = tier == 1 and PushRules.GlyphWaveBigger(ours, theirs),
		towerOnMe = towerOnMe,
		-- The deflect's walk-out on this tower is running (not its wait while our creeps tank).
		deflectWalk = type(bot._deaggroWalk) == "table"
			and bot._deaggroWalk.waiting == false
			and bot._deaggroWalk.tower == tower,
		heroNear = heroNear,
		hpLost = hpLost,
		hurt = hurt,
		stayOff = sameWait ~= nil and sameWait.stayOff == true,
	}
	local mode, why = PushRules.GlyphWait(waitInput)
	-- #322: under a glyphed tier 1, an enemy hero in reach is fought when we outnumber them (PushRules.GlyphFight).
	-- A staying bot has its own hero rule (PushRules.GlyphStayFight, in Push.GlyphStayThink).
	local fightTarget, fightWhy = nil, "multishot"
	if mode == "stay" then
		fightWhy = "stay"
	elseif tier == 1 and mode ~= "back" then
		local targetDist = nil
		for _, enemy in ipairs(Fu.GetEnemiesNearLoc(towerLocation, 1200) or {}) do
			if Fu.IsValidHero(enemy) and not enemy:IsIllusion() and Fu.CanBeAttacked(enemy) then
				local d = GetUnitToUnitDistance(bot, enemy)
				if fightTarget == nil or Fu.GetHP(enemy) < Fu.GetHP(fightTarget) then
					fightTarget, targetDist = enemy, d
				end
			end
		end
		local fight
		fight, fightWhy = PushRules.GlyphFight({
			tier = tier,
			hp = Fu.GetHP(bot),
			allies = allies,
			enemies = enemies,
			targetDist = targetDist,
		})
		if not fight then
			fightTarget = nil
		end
	end
	if wait == nil or wait.tower ~= tower then
		if wait ~= nil then
			GlyphWaitEnd(bot, "retarget")
		end
		local name = string.gsub(tower:GetUnitName(), "npc_dota_", "")
		wait = {
			tower = tower,
			name = name,
			start = now,
			seenAt = now,
			maxDist = 0,
			holdMaxDist = 0,
			moves = 0,
			backs = 0,
			repaths = 0,
			stalls = 0,
			edgeSlot = GlyphBotSlot(bot),
		}
		bot._glyphWait = wait
	end
	-- Seconds since this wait last ran here: more than Push.GLYPH_GAP means the bot was out of it (another mode, or an
	-- earlier branch of PushThink), and the distance it comes back at is not the wait's hold (#12 items 42 / 105, game
	-- 102 t=1778: Death Prophet clamped at 1396, then holdMaxDist=1456). After a gap holdMaxDist is not sampled until the
	-- bot is back within the wait's cap (reach + GLYPH_BACK_MAX); gaps= counts them.
	local gap = now - (wait.seenAt or now)
	wait.lastGap = gap
	wait.lane, wait.seenAt, wait.reach = lane, now, reach
	wait.allies, wait.enemies, wait.creeps = allies, enemies, creeps
	wait.maxDist = math.max(wait.maxDist, distance)
	-- Seconds inside the tower's reach while this wait ran (glyph-end inReach=, #402): the time since the last think,
	-- not across a gap.
	if gap > 0 and gap <= Push.GLYPH_GAP and distance < reach then
		wait.inReach = (wait.inReach or 0) + gap
	end
	if gap > Push.GLYPH_GAP then
		wait.gaps = (wait.gaps or 0) + 1
		wait.regain = true
	end
	if wait.regain and distance <= reach + GLYPH_BACK_MAX then
		wait.regain = nil
	end
	if not wait.regain and mode ~= "back" and now - wait.start >= 2 then
		wait.holdMaxDist = math.max(wait.holdMaxDist, distance)
	end
	-- #87 stay: its start, and its end once (a wait that left the stay does not come back, PushRules.GlyphStayBlock).
	wait.stayOurs = string.format("%d/%d", math.floor(ours.hp), ours.n)
	wait.stayTheirs = string.format("%d/%d", math.floor(theirs.hp), theirs.n)
	wait.staying = mode == "stay"
	-- The stay's last think (glyph-stay-end held=, hpLost=): every stay think, and the think that ends the stay unless the
	-- bot was out of the wait just before it (gap: the loss came in another mode).
	if mode == "stay" or wait.stayStart ~= nil and not wait.stayOff and gap <= Push.GLYPH_GAP then
		wait.stayLastAt, wait.stayLastHp = now, hp
	end
	if mode == "stay" and wait.stayStart == nil then
		wait.stayStart, wait.stayHp = now, hp
		wait.stayActs = { hold = 0, creeps = 0, hero = 0, tower = 0 }
		wait.staySwings = 0
	elseif mode ~= "stay" and wait.stayStart ~= nil and not wait.stayOff then
		wait.stayOff = true
		local endWhy = why
		if why == "tier1" then
			endWhy = PushRules.GlyphStayBlock(waitInput) or why
		end
		Push.GlyphStayEnd(bot, wait, endWhy, hp)
	end
	if (mode ~= wait.mode or why ~= wait.why) and now >= (wait.logAt or -999) then
		wait.mode, wait.why, wait.logAt = mode, why, now + 1
		if not Fu.IsMeepoClone(bot) then
			local left, source = PushRules.GlyphLeft(GlyphRemaining(tower), now - wait.start)
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s glyph-wait lane=%s tower=%s tier=%d mode=%s why=%s left=%.1f src=%s allies=%d enemies=%d creeps=%d dist=%d reach=%d hp=%.2f fight=%s ours=%s theirs=%s",
					now,
					ShortHeroName(bot),
					tostring(lane),
					wait.name,
					tier,
					mode,
					why,
					left,
					source,
					allies,
					enemies,
					creeps,
					math.floor(distance),
					math.floor(reach),
					Fu.GetHP(bot),
					fightWhy,
					wait.stayOurs,
					wait.stayTheirs
				)
			)
		end
	end
	-- #87: a staying bot attacks (a hero we outnumber, the enemy creeps, the tower) or re-positions behind our creeps;
	-- none of the walk-out, the step-back or the edge below.
	if mode == "stay" then
		wait.exit = nil
		return Push.GlyphStayThink(bot, wait, tower, {
			now = now,
			reach = reach,
			hp = hp,
			allies = allies,
			enemies = enemies,
			hero = stayHero,
			heroDist = stayHeroDist,
			ours = ours,
		})
	end
	if fightTarget ~= nil then
		wait.goal = nil
		wait.exit = nil
		if wait.fightTarget ~= fightTarget or now >= (wait.fightLogAt or -999) then
			wait.fightTarget, wait.fightLogAt = fightTarget, now + 3
			if not Fu.IsMeepoClone(bot) then
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s glyph-fight why=%s tower=%s target=%s targetHp=%.2f allies=%d enemies=%d dist=%d hp=%.2f",
						now,
						ShortHeroName(bot),
						fightWhy,
						wait.name,
						ShortHeroName(fightTarget),
						Fu.GetHP(fightTarget),
						allies,
						enemies,
						math.floor(GetUnitToUnitDistance(bot, fightTarget)),
						Fu.GetHP(bot)
					)
				)
			end
		end
		-- Game 098 t=740-741: Valve's attack mode took over the fight and the glyph leave (#297,
		-- Usage.LeaveGlyphedTower) walked Phantom Lancer out a second later. The leave skips a bot above 50% HP
		-- while this stamp is ahead (the Glyph's time left).
		local fightLeft = PushRules.GlyphLeft(GlyphRemaining(tower), now - wait.start)
		bot._glyphFightUntil = now + math.max(1, fightLeft or 1)
		bot:Action_AttackUnit(fightTarget, true)
		return true
	end
	-- Low HP or outnumbered still walks out of the reach first. Game 093, 23:10: mode=back
	-- returned here, PushThink then attacked a creep under the tower, and Furion and OD stayed
	-- inside (glyph-end maxDist 568 and 766, reach 868, moves 0). Once outside, the lane-front
	-- step back below takes over.
	if mode == "back" and distance >= reach + 50 then
		wait.goal = nil
		wait.exit = nil
		return false
	end
	if wait.baseX == nil then
		wait.baseX, wait.baseY, wait.edgeSlot = GlyphEdgeDirection(tower, lane, bot)
		-- #402: the lane frame, out past the cap (nil: the tower is not on this lane, the arc stays).
		wait.lanePath = GlyphLanePath(tower, lane, reach, reach + GLYPH_BACK_MAX + 200, wait.baseX, wait.baseY)
	end
	local baseX, baseY = wait.baseX, wait.baseY
	local botLocation = bot:GetLocation()
	-- #402: the bot's signed distance from the lane path (nil without one), and the lane spot `radius` from the tower on
	-- the bot's side of the path, inside the corridor.
	local botLat = wait.lanePath ~= nil and GlyphLaneRules.Lateral(wait.lanePath, botLocation.x, botLocation.y) or nil
	local function laneAt(radius)
		if botLat == nil then
			return nil
		end
		local maxLat = GlyphLaneRules.LATERAL_MAX
		return GlyphLaneSpot(wait, towerLocation, radius, math.max(-maxLat, math.min(maxLat, botLat)), botLocation.z)
	end
	local function edgeAt(radius)
		local x, y = PushRules.GlyphEdgePoint(
			towerLocation.x,
			towerLocation.y,
			botLocation.x,
			botLocation.y,
			baseX,
			baseY,
			radius,
			PushRules.GLYPH_EDGE_ARC
		)
		return Vector(x, y, botLocation.z)
	end
	-- The farthest a waiting bot goes from the tower: its reach + GLYPH_BACK_MAX (#12 game 101 29:08-29:15: Lina, Earth
	-- Spirit and Death Prophet read holdMaxDist 1404-1477 against a cap of about 1370).
	local cap = reach + GLYPH_BACK_MAX
	-- A move order; a new goal (100+ from the last one) counts as a move. A goal past the cap is pulled in to it, on
	-- the line from the tower.
	local function moveTo(goal)
		local gx, gy = goal.x - towerLocation.x, goal.y - towerLocation.y
		local goalDist = math.sqrt(gx * gx + gy * gy)
		if goalDist > cap then
			goal = Vector(towerLocation.x + gx / goalDist * cap, towerLocation.y + gy / goalDist * cap, goal.z)
		end
		if wait.goal == nil or Fu.GetLocationToLocationDistance(wait.goal, goal) > 100 then
			wait.moves = wait.moves + 1
		end
		wait.goal = goal
		bot:Action_MoveToLocation(goal)
		return true
	end
	-- Out of the tower's reach first (#12, games 089 and 091): to passable exit points, near the lane on the bot's own
	-- bearing (no walk of the whole group to one spot) unless the tower hits it (then straight back along the lane),
	-- the next one when it gains nothing for 1s (PushRules.GlyphExitPoints / GlyphExitStalled). The multishot of a T2+
	-- hits targets other than its attack target, hence the damage check.
	if distance < reach + 50 then
		local towerHit = tower:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(0.5)
		local exit = wait.exit
		local repathWhy = nil
		-- A slowed bot gets longer to gain, a rooted or stunned one is not stalled (PushRules.GlyphExitStalled).
		local speedRatio, moveSpeed = 1, bot:GetCurrentMovementSpeed() or 0
		if bot:IsRooted() or bot:IsStunned() or bot:IsNightmared() then
			speedRatio = 0
		else
			local baseSpeed = bot:GetBaseMovementSpeed()
			if type(baseSpeed) == "number" and baseSpeed > 0 then
				speedRatio = math.min(1, moveSpeed / baseSpeed)
			end
		end
		-- Hit now or in the last second (the multishot of a Glyphed T2+ does not need the bot as its target).
		local hitNow = towerHit or bot:WasRecentlyDamagedByTower(1.0)
		local function awayPoint()
			local awayX, awayY = PushRules.GlyphAwayPoint(
				towerLocation.x,
				towerLocation.y,
				botLocation.x,
				botLocation.y,
				baseX,
				baseY,
				reach + 100
			)
			return { x = awayX, y = awayY, kind = "away" }
		end
		if exit == nil or (towerHit and not exit.towerHit) then
			repathWhy = exit ~= nil and "tower-hit" or nil
			local stalledBefore = exit ~= nil and exit.stalled == true
			local points = PushRules.GlyphExitPoints({
				tx = towerLocation.x,
				ty = towerLocation.y,
				x = botLocation.x,
				y = botLocation.y,
				bx = baseX,
				by = baseY,
				radius = reach + 100,
				lane = GlyphLanePoint(tower, lane, reach + 100, baseX, baseY),
				towerHit = towerHit,
				passable = function(x, y)
					return IsLocationPassable(Vector(x, y, botLocation.z))
				end,
			})
			-- #402: on the lane, only exits inside the corridor, and the lane point first while the tower hits.
			if wait.lanePath ~= nil then
				points = GlyphLaneRules.CorridorExits(points, {
					towerHit = towerHit,
					lateralOf = function(x, y)
						return GlyphLaneRules.Lateral(wait.lanePath, x, y)
					end,
				})
			end
			local from = exit ~= nil and exit.points[exit.index].kind or nil
			-- Hit after a stall in this exit (game 100 t=1389-1392, Keeper of the Light: stalled at 726 toward the
			-- lane, the tower-hit repath at 728 sent him back to the lane-back point he had stalled on, HP 0.48 to
			-- 0.27): straight away first (PushRules.GlyphStallAway).
			-- Two stalls in this wait already (game 104 fix, see below): straight away, moved directly.
			local direct = (wait.stalls or 0) >= 2
			if stalledBefore and PushRules.GlyphStallAway(distance, reach, hitNow) or direct then
				table.insert(points, 1, awayPoint())
			end
			exit = {
				points = points,
				index = 1,
				towerHit = towerHit,
				progress = {},
				from = from,
				stalled = stalledBefore,
				direct = direct,
			}
			wait.exit = exit
			PushRules.GlyphExitStalled(exit.progress, distance, now, speedRatio)
		elseif PushRules.GlyphExitStalled(exit.progress, distance, now, speedRatio) then
			repathWhy = "stalled"
			exit.from = exit.points[exit.index].kind
			exit.stalled = true
			-- Stalled inside the reach while the tower hits it (#12 game 100: Keeper of the Light t=1389 at 726 of
			-- 868): straight away from the tower, no other exit point (each one is another turn under the shots), and
			-- no tower-hit rebuild after it. Else only a point whose walk does not pass closer to the tower (game 099
			-- 23:12, Earth Spirit: lane and own took him from 835 back to 458 and 279); none: straight away.
			local nextIndex = nil
			if PushRules.GlyphStallAway(distance, reach, hitNow) then
				exit.towerHit = true
			else
				nextIndex = PushRules.GlyphExitNext(exit.points, exit.index, {
					tx = towerLocation.x,
					ty = towerLocation.y,
					x = botLocation.x,
					y = botLocation.y,
					distance = distance,
				})
			end
			if nextIndex == nil then
				nextIndex = #exit.points + 1
				for i, point in ipairs(exit.points) do
					if point.kind == "away" then
						nextIndex = i
						break
					end
				end
				exit.points[nextIndex] = awayPoint()
			end
			exit.index = nextIndex
			-- The second stall in one wait (game 104 15:46-15:52: Death Prophet's `glyph-wait-repath why=stalled` n=1 and
			-- n=3, HP 0.76 to 0.55, she stood 3.5s under the Glyphed T2 and died with no enemy hero near): a direct move
			-- (Action_MoveDirectly, no path) straight away from the tower from now on in this wait.
			wait.stalls = (wait.stalls or 0) + 1
			if wait.stalls >= 2 then
				exit.direct = true
				exit.points[#exit.points + 1] = awayPoint()
				exit.index = #exit.points
			end
		end
		if repathWhy ~= nil then
			wait.repaths = wait.repaths + 1
			if not Fu.IsMeepoClone(bot) then
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s glyph-wait-repath why=%s tower=%s from=%s to=%s dist=%d reach=%d n=%d hp=%.2f ms=%d slow=%.2f hit=%s move=%s",
						now,
						ShortHeroName(bot),
						repathWhy,
						wait.name,
						tostring(exit.from),
						exit.points[exit.index].kind,
						math.floor(distance),
						math.floor(reach),
						wait.repaths,
						Fu.GetHP(bot),
						math.floor(moveSpeed),
						speedRatio,
						hitNow and "yes" or "no",
						exit.direct and "direct" or "path"
					)
				)
			end
		end
		local point = exit.points[exit.index]
		if exit.direct then
			wait.goal = Vector(point.x, point.y, botLocation.z)
			bot:Action_MoveDirectly(wait.goal)
			return true
		end
		return moveTo(Vector(point.x, point.y, botLocation.z))
	end
	wait.exit = nil
	-- Hit a hero, else a creep: one the bot reaches from where it stands, or one it walks to that stands outside the
	-- tower's reach and within 300 of it (no chase away from it). Glyphed creeps (3s) and the tower itself fail
	-- Fu.CanBeAttacked.
	local attackRange = bot:GetAttackRange()
	local function canHit(unit, isCreep)
		if not Fu.IsValid(unit) or not Fu.CanBeAttacked(unit) then
			return false
		end
		-- Only well inside the cap of the tower (cap - 150, inside the clamp line below), so the attack order does not
		-- follow a unit out past it.
		local toTower = GetUnitToUnitDistance(unit, tower)
		if toTower > cap - 150 then
			return false
		end
		-- A creep inside the tower's reach is no target (#402, sparring game t=1617-1622: Viper got out to 918 of a 868
		-- reach, then stood at 817-848 under the multishot from t=1619, when the Glyph's 3s on the creeps ran out, until
		-- the Glyph ended). The attack order follows the creep, and the walk out and the attack took turns at the reach.
		if isCreep and toTower <= reach then
			return false
		end
		if GetUnitToUnitDistance(bot, unit) <= attackRange + 50 then
			return true
		end
		return toTower <= reach + 300 and toTower > reach
	end
	-- Past the cap (an attack order that followed a unit walking away, or a walk around trees): back in to the edge
	-- at cap - 100 on its own bearing first. Line (once per wait): glyph-wait-clamp. From cap - 50, before the bot is
	-- past the cap (game 106 fix A.8: the clamp acted only after the bot had crossed it, 24:01 Zeus dist=1406 cap=1368).
	if distance > cap - 50 then
		if not wait.clampLogged and not Fu.IsMeepoClone(bot) then
			wait.clampLogged = true
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s glyph-wait-clamp tower=%s dist=%d cap=%d reach=%d mode=%s hp=%.2f active=%s gap=%.1f off=%s",
					now,
					ShortHeroName(bot),
					wait.name,
					math.floor(distance),
					math.floor(cap),
					math.floor(reach),
					tostring(mode),
					Fu.GetHP(bot),
					tostring(bot:GetActiveMode()),
					wait.lastGap or 0,
					Push.GlyphOffText(wait, now)
				)
			)
		end
		-- #402: on the lane, back to the lane spot at cap - 100 on the bot's side of the path.
		return moveTo(laneAt(cap - 100) or edgeAt(cap - 100))
	end
	local target, lowestHealth = nil, math.huge
	local threatHero = false
	local heroRadius = math.max(math.min(attackRange + 150, 1600), GLYPH_THREAT_RADIUS)
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(heroRadius, true, BotMode.None) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local heroDistance = GetUnitToUnitDistance(bot, enemyHero)
			if heroDistance <= attackRange + 150 and canHit(enemyHero) then
				if enemyHero:GetHealth() < lowestHealth then
					target, lowestHealth = enemyHero, enemyHero:GetHealth()
				end
			elseif heroDistance <= GLYPH_THREAT_RADIUS then
				threatHero = true
			end
		end
	end
	if target == nil then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(attackRange + 200, 1600), true) or {}) do
			if canHit(creep, true) then
				target = creep
				break
			end
		end
	end
	if target ~= nil then
		bot:Action_AttackUnit(target, true)
		return true
	end
	-- Nothing to hit: never stand still (game 078). Closest waiting ally, from 2s into the wait (they arrive together).
	local allyGoals, allyHere = GlyphWaitingAllies(bot, tower, now)
	if now - wait.start >= 2 then
		local closest = PushRules.NearestDistance(botLocation.x, botLocation.y, allyHere)
		-- The latest gap, not the smallest one since the wait started. Bots who arrive together
		-- used to keep that first small number on the glyph-end line.
		if closest ~= nil then
			wait.spread = closest
		end
	end
	-- Step back toward our side while an enemy hero it can't hit is near enough to cast, or a hero, creep (a glyphed
	-- one, or one inside the tower's range) or the tower (#12: a shot that lands as it leaves the reach) hit it in the
	-- last second; 1s more after that, up to the cap - 100 (inside the clamp line, game 106 fix A.8).
	local radius = reach + 100
	if
		threatHero
		or bot:WasRecentlyDamagedByAnyHero(1)
		or bot:WasRecentlyDamagedByCreep(1)
		or bot:WasRecentlyDamagedByTower(1)
	then
		if now >= (wait.backUntil or -999) then
			wait.backs = wait.backs + 1
		end
		wait.backRadius = math.min(math.max(distance, reach + 100) + GLYPH_BACK_STEP, cap - 100)
		wait.backUntil = now + 1
	end
	if now < (wait.backUntil or -999) then
		radius = wait.backRadius or radius
		-- On walkable ground (#12): the bot's own bearing, else straight back along the lane, else the side-step below
		-- (it checks passability too).
		if distance < radius - 100 and wait.lanePath ~= nil then
			-- #402: on the lane, the lane spot at that distance on the bot's side of the path, else the path itself,
			-- else the side-step below (along the lane too). Never the arc.
			local laneGoal = laneAt(radius)
			if laneGoal ~= nil and not IsLocationPassable(laneGoal) then
				laneGoal = GlyphLaneSpot(wait, towerLocation, radius, 0, botLocation.z)
			end
			if laneGoal ~= nil and IsLocationPassable(laneGoal) then
				return moveTo(laneGoal)
			end
		elseif distance < radius - 100 then
			local goal = edgeAt(radius)
			if not IsLocationPassable(goal) then
				goal = Vector(towerLocation.x + baseX * radius, towerLocation.y + baseY * radius, botLocation.z)
			end
			if IsLocationPassable(goal) then
				return moveTo(goal)
			end
		end
	end
	-- The first spot of this wait on the edge: the bot's team slot (PushRules.GlyphSlotGoal, cursor review fix A.1), once
	-- per wait, when that spot is walkable. The walk goes along the edge in steps of at most 0.3 rad
	-- (PushRules.GlyphSlotStep): a straight walk from the lane exit to a slot 0.4-0.8 rad away cuts back into the
	-- reach. It ends when the bot is at its slot's angle, a step is not walkable or would pass within reach + 25 of the
	-- tower, or the arc's walk time + 1s (at most 5s) is up; then the side-step below takes over. Not while it backs
	-- off. Line, once per wait when it ends: glyph-wait-slot why=arrived|timeout|in-reach|blocked|spot-blocked.
	-- On the lane (#402; #87 game 211 fix) the slot is the bot's place in the dice-five (Push.GlyphDiceSlot: five spots
	-- from reach + 150 to + 390, 150 either side of the path, the middle on it), one straight walk along the lane; the
	-- same ends (arrived: within GlyphLaneRules.HOLD; spot-blocked: no slot or nothing walkable), and the line adds
	-- spot=lane along= lat= (the bot's distance from the lane path when it ended). The walk itself does not end with
	-- them: the bot walks to its slot and holds there for the rest of the wait (below), with no side-steps.
	-- The pick waits Push.GLYPH_PICK_DELAY into the wait: the bots think one after another, so on the Glyph's first
	-- think only the first bot has a wait yet, and it would pick alone instead of with the others by their order.
	if
		wait.lanePath ~= nil
		and wait.slotGoal == nil
		and now >= (wait.backUntil or -999)
		and now - wait.start >= Push.GLYPH_PICK_DELAY
	then
		local dice = Push.GlyphDiceSlot(bot, wait, tower, towerLocation, reach, botLocation.z, now)
		local spot = dice.spot
		local speed = math.max(150, bot:GetCurrentMovementSpeed() or 0)
		local walk = spot ~= nil and GetUnitToLocationDistance(bot, spot) or 0
		wait.slotGoal = {
			startAt = now,
			untilAt = now + math.min(5, walk / speed + 1),
			arc = 0,
			spot = spot,
			along = dice.along or 0,
		}
		if spot == nil or dice.blocked then
			wait.slotGoal.endWhy = "spot-blocked"
		end
	end
	if wait.lanePath ~= nil then
		Push.GlyphDiceLog(bot, wait, now)
		local laneSlot = wait.slotGoal
		if laneSlot and laneSlot.endWhy == nil and laneSlot.spot ~= nil and now >= (wait.backUntil or -999) then
			local spot = laneSlot.spot
			if GetUnitToLocationDistance(bot, spot) <= GlyphLaneRules.HOLD then
				laneSlot.endWhy = "arrived"
			elseif now >= laneSlot.untilAt then
				laneSlot.endWhy = "timeout"
			elseif
				PushRules.PointToSegment(towerLocation.x, towerLocation.y, botLocation.x, botLocation.y, spot.x, spot.y)
				< reach + 25
			then
				laneSlot.endWhy = "in-reach"
			end
		end
	elseif wait.slotGoal == nil and now >= (wait.backUntil or -999) then
		local slotX, slotY = PushRules.GlyphSlotGoal(
			towerLocation.x,
			towerLocation.y,
			botLocation.x,
			botLocation.y,
			baseX,
			baseY,
			wait.edgeSlot,
			radius
		)
		local _, _, _, arcLeft = PushRules.GlyphSlotStep(
			towerLocation.x,
			towerLocation.y,
			botLocation.x,
			botLocation.y,
			baseX,
			baseY,
			wait.edgeSlot,
			radius
		)
		local speed = math.max(150, bot:GetCurrentMovementSpeed() or 0)
		wait.slotGoal = {
			startAt = now,
			untilAt = now + math.min(5, arcLeft * radius / speed + 1),
			arc = arcLeft,
		}
		if not IsLocationPassable(Vector(slotX, slotY, botLocation.z)) then
			wait.slotGoal.endWhy = "spot-blocked"
		end
	end
	local slotGoal = wait.slotGoal
	if wait.lanePath == nil and slotGoal and slotGoal.endWhy == nil and now >= (wait.backUntil or -999) then
		local stepX, stepY, arrived = PushRules.GlyphSlotStep(
			towerLocation.x,
			towerLocation.y,
			botLocation.x,
			botLocation.y,
			baseX,
			baseY,
			wait.edgeSlot,
			radius
		)
		if arrived then
			slotGoal.endWhy = "arrived"
		elseif now >= slotGoal.untilAt then
			slotGoal.endWhy = "timeout"
		elseif
			PushRules.PointToSegment(towerLocation.x, towerLocation.y, botLocation.x, botLocation.y, stepX, stepY)
			< reach + 25
		then
			slotGoal.endWhy = "in-reach"
		elseif not IsLocationPassable(Vector(stepX, stepY, botLocation.z)) then
			slotGoal.endWhy = "blocked"
		else
			return moveTo(Vector(stepX, stepY, botLocation.z))
		end
	end
	if slotGoal and slotGoal.endWhy ~= nil and not slotGoal.logged then
		slotGoal.logged = true
		if not Fu.IsMeepoClone(bot) then
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s glyph-wait-slot tower=%s slot=%d why=%s arc=%.2f left=%.2f took=%.1f dist=%d reach=%d spot=%s along=%d lat=%s",
					now,
					ShortHeroName(bot),
					wait.name,
					(wait.lanePath ~= nil and wait.dice ~= nil and wait.dice.index) or wait.edgeSlot or 0,
					slotGoal.endWhy,
					slotGoal.arc or 0,
					math.abs(
						PushRules.GlyphSlotAngle(wait.edgeSlot)
							- PushRules.GlyphBearing(
								towerLocation.x,
								towerLocation.y,
								botLocation.x,
								botLocation.y,
								baseX,
								baseY
							)
					),
					now - (slotGoal.startAt or now),
					math.floor(distance),
					math.floor(reach),
					wait.lanePath ~= nil and "lane" or "arc",
					math.floor(slotGoal.along or 0),
					botLat ~= nil and tostring(math.floor(math.abs(botLat))) or "-"
				)
			)
		end
	end
	-- #87 (game 211 fix, maintainer 2026-12-20: "whichever that dont make them stuck or stumbled upon each other an
	-- creep wave"): on the lane the bot walks to its dice slot and holds there, within GlyphLaneRules.HOLD, with no
	-- move order (Push.GlyphHold), instead of game 078's never-stand-still side-steps: in the 300-wide corridor those
	-- could not keep 300 apart and paced the bots in and out (game 211: glyph-end spread=54, 73 and 80). A walk whose
	-- straight line would pass inside the tower's reach goes out to the slot's side of the path first. While it backs
	-- off past its slot it holds out there until the back-off ends; no slot (a sixth bot): it holds where it stands.
	if wait.lanePath ~= nil then
		local dice = wait.dice
		local spot = dice ~= nil and dice.spot or nil
		if spot ~= nil and now < (wait.backUntil or -999) and (dice.along or 0) < radius - 100 then
			spot = nil
		end
		-- Backed off twice in this wait (an enemy hero in front of the tower sends it back each time it returns): it
		-- stays out where it is, behind its slot, for the rest of the wait instead of walking in again.
		if spot ~= nil and (wait.backs or 0) >= 2 and distance > (dice.along or 0) + GlyphLaneRules.HOLD then
			spot = nil
		end
		-- Arrived: within ARRIVE, or within HOLD for 1s (another unit on the spot). Then it holds while within HOLD.
		local slotDistance = spot ~= nil and GetUnitToLocationDistance(bot, spot) or 0
		if spot ~= nil then
			if slotDistance > GlyphLaneRules.HOLD then
				wait.atSlot, wait.nearSlotAt = nil, nil
			elseif slotDistance <= GlyphLaneRules.ARRIVE then
				wait.atSlot = true
			else
				wait.nearSlotAt = wait.nearSlotAt or now
				if now - wait.nearSlotAt >= 1 then
					wait.atSlot = true
				end
			end
		end
		if spot ~= nil and not wait.atSlot then
			if
				PushRules.PointToSegment(towerLocation.x, towerLocation.y, botLocation.x, botLocation.y, spot.x, spot.y)
				< reach + 25
			then
				local outSpot = GlyphLaneSpot(
					wait,
					towerLocation,
					math.max(distance, reach + GlyphLaneRules.WAIT_LINE),
					dice.lat or 0,
					botLocation.z
				)
				if outSpot ~= nil and IsLocationPassable(outSpot) then
					return moveTo(outSpot)
				end
			end
			return moveTo(spot)
		end
		if spot ~= nil then
			Push.GlyphSlotSpread(bot, wait)
		end
		return Push.GlyphHold(bot, wait, spot or botLocation)
	end
	-- Side-step along the edge (at the step-back distance while backing): a new step every 0.5-1s or on arrival,
	-- alternating, away from the other waiting allies.
	if wait.goal == nil or now >= (wait.stepAt or -999) or GetUnitToLocationDistance(bot, wait.goal) < 50 then
		local interval = RandomFloat(0.5, 1.0)
		local step = math.min(350, math.max(150, bot:GetCurrentMovementSpeed() * interval))
		if wait.side == nil then
			-- Start toward the side of the tower -> fountain line the bot is on (away from the middle), so bots that
			-- start on the same think don't slide as a clump.
			local ux, uy = botLocation.x - towerLocation.x, botLocation.y - towerLocation.y
			wait.side = (baseX * uy - baseY * ux) >= 0 and 1 or -1
		end
		local x, y, side = PushRules.GlyphSideStep({
			tx = towerLocation.x,
			ty = towerLocation.y,
			x = botLocation.x,
			y = botLocation.y,
			bx = baseX,
			by = baseY,
			radius = radius,
			step = step,
			side = wait.side,
			maxAngle = PushRules.GLYPH_EDGE_ARC,
			allies = allyGoals,
			minGap = PushRules.GLYPH_SPREAD,
			passable = function(x, y)
				return IsLocationPassable(Vector(x, y, botLocation.z))
			end,
		})
		wait.side, wait.stepAt = -side, now + interval
		return moveTo(Vector(x, y, botLocation.z))
	end
	bot:Action_MoveToLocation(wait.goal)
	return true
end
-- A lane's push that was on (0.5+) and is now off: one line naming the gate (throttled per bot).
local function LogPushGate(bot, lane, desire)
	bot._pushLastDesire = bot._pushLastDesire or {}
	local was = bot._pushLastDesire[lane] or 0
	bot._pushLastDesire[lane] = desire
	if was >= 0.5 and desire <= 0 and bot._pushGate ~= nil then
		if DotaTime() >= (bot._pushGateLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._pushGateLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s push-gate lane=%s why=%s was=%.2f mode=%s",
					DotaTime(),
					ShortHeroName(bot),
					tostring(lane),
					bot._pushGate,
					was,
					tostring(bot:GetActiveMode())
				)
			)
		end
	end
	-- In an advantage window, once per bot and window (#12, game 087: Radiant's four windows printed no push line at
	-- all, since the line above needs a push that was on first): why this bot does not push the window's lane. Not
	-- for a bot already in that lane's push mode; from 2s into the window. why=low: no gate, the lane's desire stayed
	-- under 0.5 (cap= names the caps of that call).
	local adv = advantageByTeam[GetTeam()]
	if
		adv ~= nil
		and adv.desire ~= nil
		and not adv.holdDropped
		and adv.startAt ~= nil
		and desire < 0.5
		and (adv.lane == nil or adv.lane == lane)
		and bot._advGateWindow ~= adv.startAt
		and DotaTime() - adv.startAt >= 2
		and bot:GetActiveMode() ~= LANE_PUSH_MODE[lane]
		and not Fu.IsMeepoClone(bot)
	then
		bot._advGateWindow = adv.startAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s push-gate-window lane=%s locked=%s why=%s desire=%.2f window=%s age=%.0f mode=%s hp=%.2f cap=%s",
				DotaTime(),
				ShortHeroName(bot),
				tostring(lane),
				tostring(adv.lane ~= nil),
				bot._pushGate or "low",
				desire,
				tostring(adv.why),
				DotaTime() - adv.startAt,
				tostring(bot:GetActiveMode()),
				Fu.GetHP(bot),
				pushCapSrc == "" and "-" or pushCapSrc
			)
		)
	end
end
-- Lane-done episodes (#12, maintainer 2026-11-22: "stay on the target" first, with stats to choose between it and
-- handing the push to the building's lane). An episode starts when PushThink keeps a bot on another lane's building
-- (LaneDoneFrontDistance) and ends when the target falls, the bot leaves push mode for 2s+, stops thinking for 3s+
-- (died), switches target, or after 20s. One line per episode:
-- [SHy-PUSH] lane-done-result lane= target= held= hits= hpDrop= fell= modeFlips= end=
--   held: seconds within attack range + 300 of the target; hits: its attacks on the target (GetLastAttackTime
--   changes while it targets it); hpDrop: target HP lost while the bot was there; modeFlips: switches between two
--   push_tower modes in the episode.
local function IsPushMode(mode)
	return mode == BotMode.PushTowerTop or mode == BotMode.PushTowerMid or mode == BotMode.PushTowerBot
end
local function LaneDoneEnd(bot, why)
	local episode = bot._laneDoneEpisode
	bot._laneDoneEpisode = nil
	if episode == nil or Fu.IsMeepoClone(bot) then
		return
	end
	local fell = not Push.IsBuildingStanding(episode.target)
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s lane-done-result lane=%s target=%s held=%.0f hits=%d hpDrop=%d fell=%s modeFlips=%d age=%.0f end=%s",
			DotaTime(),
			ShortHeroName(bot),
			tostring(episode.lane),
			episode.name,
			episode.held,
			episode.hits,
			math.floor(episode.hpDrop),
			fell and "yes" or "no",
			episode.modeFlips,
			DotaTime() - episode.start,
			why
		)
	)
end
local function LaneDoneStart(bot, lane, target)
	local episode = bot._laneDoneEpisode
	if episode ~= nil and episode.target == target then
		return
	end
	if episode ~= nil then
		LaneDoneEnd(bot, "retarget")
	end
	local now = DotaTime()
	bot._laneDoneEpisode = {
		lane = lane,
		target = target,
		name = tostring(target:GetUnitName()),
		start = now,
		tickAt = now,
		held = 0,
		hits = 0,
		hpDrop = 0,
		hp = target:GetHealth(),
		modeFlips = 0,
		mode = bot:GetActiveMode(),
		lastAttackAt = bot:GetLastAttackTime(),
		pushSeenAt = now,
	}
end
-- Once per think (Push.GetPushDesire runs for each lane).
local function LaneDoneTick(bot)
	local episode = bot._laneDoneEpisode
	local now = DotaTime()
	if episode == nil or episode.tickAt == now then
		return
	end
	local dt = now - episode.tickAt
	episode.tickAt = now
	local why = PushRules.LaneDoneEpisodeEnd({
		targetAlive = Push.IsBuildingStanding(episode.target),
		botAlive = bot:IsAlive(),
		gap = dt,
		outOfPush = now - episode.pushSeenAt,
		age = now - episode.start,
	})
	if why ~= nil then
		LaneDoneEnd(bot, why)
		return
	end
	local mode = bot:GetActiveMode()
	if IsPushMode(mode) then
		episode.pushSeenAt = now
		if IsPushMode(episode.mode) and mode ~= episode.mode then
			episode.modeFlips = episode.modeFlips + 1
		end
		episode.mode = mode
	end
	-- An unseen target keeps its last HP and counts as not near (the episode stays open until it falls or the cap).
	local seen = episode.target:CanBeSeen()
	local hp = seen and episode.target:GetHealth() or episode.hp
	local near = seen and GetUnitToUnitDistance(bot, episode.target) <= bot:GetAttackRange() + 300
	if near then
		episode.held = episode.held + dt
		episode.hpDrop = episode.hpDrop + math.max(0, episode.hp - hp)
	end
	episode.hp = hp
	local lastAttackAt = bot:GetLastAttackTime()
	if lastAttackAt ~= episode.lastAttackAt and bot:GetAttackTarget() == episode.target then
		episode.hits = episode.hits + 1
	end
	episode.lastAttackAt = lastAttackAt
end
function Push.GetPushDesire(bot, lane)
	Push.Step("push.entry")
	LaneDoneTick(bot)
	if
		bot:IsInvulnerable()
		or not bot:IsHero()
		or not bot:IsAlive()
		or not stringIncludes(bot:GetUnitName(), "hero")
		or bot:IsIllusion()
	then
		return BotModeDesire.None
	end
	-- A human's push order (#222, bots/lib/systems/human_orders.lua: `!push <lane>`, a ping on an enemy building or
	-- its wave, of any ping type): before the level and lane checks below, which would refuse it.
	-- A request for the lane this bot pushes already is a floor: its own push desire stays when higher (game 276, t=2799:
	-- an advantage push at 0.90 would drop to the request's 0.75; HumanOrders.PushDesire keepOwn, logged push-own).
	local orderDesire, keepOwn = HumanOrders.PushDesire(bot, lane)
	local orderFloor = nil
	if orderDesire ~= nil then
		NoteOrderLane(lane)
		if not keepOwn or bot:GetLevel() < 6 then
			bot.pushDesire = orderDesire
			return orderDesire
		end
		orderFloor = orderDesire
	end
	-- A human's danger ping in the enemy base called its siege off, or a human called this bot to the Tormentor (#222,
	-- game 253). The mark keeps the strength push (strength_push.lua Joins) from raising the lane again.
	if orderFloor == nil and (HumanOrders.BaseHeld(bot, lane) or HumanOrders.TormentorCalled(bot)) then
		bot._pushHeldAt = bot._pushHeldAt or {}
		bot._pushHeldAt[lane] = DotaTime()
		bot.pushDesire = 0
		return BotModeDesire.None
	end
	if bot:GetLevel() < 6 then
		return BotModeDesire.None
	end
	-- Set by the helper when this lane's desire was raised for a group push (read below, this call only).
	bot._pushRaisedAt = nil
	bot._pushGate = nil
	local desire = math.min(Push.GetPushDesireHelper(bot, lane), 1)
	Push.Step("push.after")
	-- A low tower in reach, or a held finish's tower after its Glyph, past this lane's gates (game 106 fix A.1 / A.2).
	Push.FinishExemptArm(bot, lane)
	desire = FinishHoldDesire(bot, lane, desire)
	desire = FinishDropOutDesire(bot, lane, desire)
	desire = Push.HgPullOutDesire(bot, lane, desire)
	-- The walk home after a push window ended (Push.WindowEndWithdrawTick, game 131 fix): a bot that pushed in the
	-- window and stays in their half with too few allies keeps its push under farm's withdraw. A high-ground pull-out
	-- walks home on its own.
	if desire >= 0.5 and Push.AdvantageActive() then
		bot._windowPushAt = DotaTime()
	end
	-- After the walk, the no-return guard gives a push back onto the same lane no desire (#87 D1,
	-- PushRules.WindowEndPushCap, WINDOW_END_NO_RETURN_DESIRE: a capped 0.25 push was still the bot's mode after the
	-- walk ended, games 328 / 329); the other lanes are free.
	local walkTick = Push.WindowEndWithdrawTick(bot)
	local uncapped, capped = desire, false
	desire, capped =
		PushRules.WindowEndPushCap(desire, walkTick.active, walkTick.noReturnLane, lane, bot._hgPullOut ~= nil)
	if capped and not walkTick.active then
		Push.LogNoReturnCapped(bot, walkTick, lane, uncapped, desire)
	end
	GlyphWaitTick(bot)
	LogPushGate(bot, lane, desire)
	-- A Roshan call the team answers outranks a push (#12, game 067 32:11: four bots called a kill-window Roshan and
	-- a 0.99 kill push won; 20s later every call was dropped window-short). bot._roshDesireNow / _roshDesireAt come
	-- from mode_roshan_generic.lua's GetDesire.
	local now = DotaTime()
	local roshDesire = bot._roshDesireNow
	local pushBefore, yielded = desire, false
	desire, yielded =
		PushRules.PushUnderRosh(desire, roshDesire, now - (bot._roshDesireAt or -999), bot._finishTowerAt == now)
	-- Evidence only (game 106 33:55): a wipe / dead3 window against a Roshan call or take.
	Push.WipeRoshSafe(Push.WipeVsRoshanNote, bot, lane, pushBefore, roshDesire, yielded, now)
	if yielded and now >= (bot._roshVsPushLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._roshVsPushLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s call-vs-push winner=roshan rosh=%.2f why=%s push=%.2f->%.2f lane=%s",
				now,
				ShortHeroName(bot),
				roshDesire,
				tostring(bot._roshWhy),
				pushBefore,
				desire,
				tostring(lane)
			)
		)
	end
	if orderFloor ~= nil then
		HumanOrders.NoteOwnPush(bot, lane, desire, orderFloor)
		desire = math.max(desire, orderFloor)
	end
	-- Farm stays under a group push this bot was asked into (mode_farm_generic.lua reads it).
	if bot._pushRaisedAt == now and desire >= 0.5 and not yielded then
		bot._groupPushJoin = { at = now, desire = desire, why = bot._pushRaisedWhy }
		-- Every enemy dead and the bot at the push: no TP away to farm or another lane (game 067 50:53-51:27: Clinkz and Death
		-- Prophet TP'd off Radiant's bottom T3 at 1246 HP with all five Radiant dead). bot._noTpUntil is read by the TP
		-- rule wrapper in ability_item_usage_generic.lua. A bot far from the lane may still TP to it.
		-- Not while the window's TP route takes this bot (Push.WindowTpTick), nor with our lane front in our own half
		-- (Push.WipeTpHoldNow): game 132 t=2169-2218.
		local windowTp = Push.WindowTpTick(bot, lane, now)
		if bot._pushRaisedWhy == "advantage:wipe" and not windowTp and Push.WipeTpHoldNow(bot, lane, now) then
			bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 2)
			if now >= (bot._wipeTpHoldLogAt or -999) then
				bot._wipeTpHoldLogAt = now + 10
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s wipe-tp-hold lane=%s desire=%.2f hp=%.2f",
						now,
						ShortHeroName(bot),
						tostring(lane),
						desire,
						Fu.GetHP(bot)
					)
				)
			end
		end
	end
	bot.pushDesire = desire
	-- Read by farm's enemy-half withdraw (mode_farm_generic.lua): a bot pushing at their Ancient doesn't walk home.
	if desire >= 0.3 then
		bot._pushActiveAt = now
	end
	if desire >= 0.5 and (bot._lastPushChatDesire or 0) < 0.5 and FarmDefend.ClaimDecisionChat("late_push") then
		local chatKey = lane == Lane.Top and "say_push_top" or (lane == Lane.Mid and "say_push_mid" or "say_push_bot")
		local chatLine = getLocalizedLine(chatKey) or getLocalizedLine("say_leave_farm_push")
		if chatLine then
			ChatRules.SayDecision(bot, chatLine, chatKey)
		end
	end
	bot._lastPushChatDesire = desire
	-- A bot carrying out a human's forced order elsewhere (#222): this lane stays under the order's desire, so a kill
	-- push (0.99) does not pull it away (maintainer, game 078: the human insisting outranks the team's calls).
	local orderCap = HumanOrders.PushCap(bot, desire)
	if orderCap ~= nil and desire > orderCap then
		bot.pushDesire = orderCap
		return orderCap
	end
	return desire
end
local function isAttackableBuilding(unit)
	return not not unit and Fu.IsValidBuilding(unit) and Fu.CanBeAttacked(unit)
end
local function isBarracks(unit)
	local unitName = unit ~= nil and unit:GetUnitName() or ""
	return stringIncludes(unitName, "rax")
end
local function isMeleeBarracks(unit)
	return isBarracks(unit) and not not unit and stringIncludes(unit:GetUnitName(), "melee")
end
-- The unit name is npc_dota_badguys_range_rax_mid: "range", not "ranged" (live game 190, PushRules.IsRangedBarracksName).
local function isRangedBarracks(unit)
	return unit ~= nil and PushRules.IsRangedBarracksName(unit:GetUnitName())
end
local function isExposedMeleeBarracks(unit)
	if not isMeleeBarracks(unit) then
		return false
	end
	local enemyTeam = GetOpposingTeam()
	local unitName = unit:GetUnitName()
	local rangedBarracks = nil
	if stringIncludes(unitName, "top") then
		rangedBarracks = GetBarracks(enemyTeam, Barracks.TopRanged)
	elseif stringIncludes(unitName, "mid") then
		rangedBarracks = GetBarracks(enemyTeam, Barracks.MidRanged)
	else
		rangedBarracks = GetBarracks(enemyTeam, Barracks.BotRanged)
	end
	return rangedBarracks == nil or not rangedBarracks:IsAlive()
end
local function isTier3Tower(unit)
	return unit == GetTower(GetOpposingTeam(), Tower.Top3)
		or unit == GetTower(GetOpposingTeam(), Tower.Mid3)
		or unit == GetTower(GetOpposingTeam(), Tower.Bot3)
end
local function isBaseTower(unit)
	return unit == GetTower(GetOpposingTeam(), Tower.Base1)
		or unit == GetTower(GetOpposingTeam(), Tower.Base2)
		or GetUnitToUnitDistance(unit, GetAncient(GetOpposingTeam())) < 500
end
local function isOuterTower(unit)
	local enemyTeam = GetOpposingTeam()
	return unit == GetTower(enemyTeam, Tower.Top1)
		or unit == GetTower(enemyTeam, Tower.Mid1)
		or unit == GetTower(enemyTeam, Tower.Bot1)
		or unit == GetTower(enemyTeam, Tower.Top2)
		or unit == GetTower(enemyTeam, Tower.Mid2)
		or unit == GetTower(enemyTeam, Tower.Bot2)
end
local outerTowerCost = 0.2
-- The team's measured damage on the base-first targets (#316, game 100; #335, game 101): every 0.5s the HP of the
-- enemy T4s (the Ancient once both are down) is sampled; dmg5s is the HP they lost over the last 5s, summed. Only
-- those buildings count: in game 101 at 18:29 a `dmg5s=3265` read on the mid barracks (spells and creeps) sent the
-- team to the T4s, which then lost 1370 in 5s, and neither fell. hitters: allies whose attack target is one of those
-- buildings; hittersSince: since when two or more have hit them (a sample more than 1s old breaks the run).
-- TempoRules.BaseDamageSource uses the measured loss only once enough hitters have run 5s, so creeps chipping a T4 and
-- the first swings do not read as the team's damage. Per team (both teams' bots share this module).
Push.buildingHp = {}
function Push.SampleBuildingDamage(now)
	local team = GetTeam()
	local state = Push.buildingHp[team]
	if state == nil then
		state = { at = -999, samples = {}, dmg5s = 0, hitters = 0, hittersSince = nil }
		Push.buildingHp[team] = state
	end
	if now - state.at < 0.5 then
		return state
	end
	local lastAt = state.at
	state.at = now
	local enemyTeam = GetOpposingTeam()
	local targets = {}
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and t4:IsAlive() then
			targets[#targets + 1] = { key = "t4-" .. id, unit = t4 }
		end
	end
	if #targets == 0 then
		local ancient = GetAncient(enemyTeam)
		if ancient ~= nil and ancient:IsAlive() then
			targets[1] = { key = "ancient", unit = ancient }
		end
	end
	local total = 0
	for _, target in ipairs(targets) do
		local list = state.samples[target.key] or {}
		state.samples[target.key] = list
		local hp = target.unit:GetHealth()
		list[#list + 1] = { t = now, hp = hp }
		while #list > 1 and list[1].t < now - 5 do
			table.remove(list, 1)
		end
		total = total + math.max(0, list[1].hp - hp)
	end
	state.dmg5s = total
	local hitters = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			local attackTarget = member:GetAttackTarget()
			for _, target in ipairs(targets) do
				if attackTarget ~= nil and attackTarget == target.unit then
					hitters = hitters + 1
					break
				end
			end
		end
	end
	if hitters < TempoRules.BASE_MEASURE_HITTERS then
		state.hittersSince = nil
	elseif state.hittersSince == nil or now - lastAt > 1 then
		state.hittersSince = now
	end
	state.hitters = hitters
	return state
end

-- The heroes' estimated damage on a T4 over 5s (TempoRules.HeroBuildingDmg5s), for when no T4 has been hit for 5s:
-- each alive allied hero within BASE_ESTIMATE_RADIUS of the enemy Ancient, one attack after the T4's armor (the
-- engine's GetActualIncomingDamage; whether it applies a building's own damage reduction is unverified) over its seconds
-- per attack. The radius is a choice (the T3s, barracks and T4s sit inside it), not game data.
Push.BASE_ESTIMATE_RADIUS = 4000
function Push.EstimateBaseDamage()
	local enemyTeam = GetOpposingTeam()
	local ancient = GetAncient(enemyTeam)
	if ancient == nil or not ancient:IsAlive() then
		return 0, 0
	end
	local target = GetTower(enemyTeam, Tower.Base1)
	if target == nil or not target:IsAlive() then
		target = GetTower(enemyTeam, Tower.Base2)
	end
	if target == nil or not target:IsAlive() then
		target = ancient
	end
	local hits = {}
	local raw = false
	-- The engine refuses GetActualIncomingDamage and GetArmor on a building we cannot see (v0.15 verification game:
	-- "[Developer] 'CDOTA_Bot_Script::GetActualIncomingDamage' called on an entity (npc_dota_badguys_tower4 ...) that
	-- cannot be seen!", several a second) and answers 0, which is the raw case below. So an unseen T4 or Ancient is
	-- that raw case at once, without asking (#348); the decision is the one the 0 gave.
	local targetSeen = target:CanBeSeen() == true
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member:IsAlive()
			and GetUnitToUnitDistance(member, ancient) <= Push.BASE_ESTIMATE_RADIUS
		then
			local damage = member:GetAttackDamage() or 0
			local reduced = targetSeen and (target:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL) or 0) or 0
			-- A building that reads no damage at all would turn the estimate off (and base-first on through the
			-- unmeasured rule): take the raw attack instead, and say so (src=estimate-raw).
			if reduced <= 0 and damage > 0 then
				reduced, raw = damage, true
			end
			hits[#hits + 1] = { damage = reduced, secondsPerAttack = member:GetSecondsPerAttack() or 1 }
		end
	end
	return TempoRules.HeroBuildingDmg5s(hits), #hits, raw, target
end

-- [SHy-PUSH] base-first-raw (#335, game 102 t=1574: `src=estimate-raw est=3433`, 953 one second later): the building
-- the estimate read, whether it is seen, invulnerable, and which backdoor / Glyph modifier it has, so a game shows why
-- GetActualIncomingDamage read 0 on it. Once per 10s per team.
Push.baseFirstRawLogAt = {}
function Push.LogBaseFirstRaw(bot, target, estimate, heroesNear)
	local team = GetTeam()
	local now = DotaTime()
	if now < (Push.baseFirstRawLogAt[team] or -999) or target == nil or target:IsNull() then
		return
	end
	Push.baseFirstRawLogAt[team] = now + 10
	local modifiers = {}
	for _, name in ipairs({
		"modifier_backdoor_protection",
		"modifier_backdoor_protection_in_base",
		"modifier_backdoor_protection_active",
		"modifier_fountain_glyph",
	}) do
		if target:HasModifier(name) then
			modifiers[#modifiers + 1] = (string.gsub(name, "modifier_", ""))
		end
	end
	-- Armor only of a seen building: the engine refuses GetArmor on an unseen one (#348).
	local okArmor, armor = false, nil
	if target:CanBeSeen() then
		okArmor, armor = pcall(function()
			return target:GetArmor()
		end)
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s base-first-raw target=%s seen=%s invuln=%s mods=%s armor=%s hp=%d est=%d heroesNear=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			(string.gsub(target:GetUnitName(), "npc_dota_", "")),
			tostring(target:CanBeSeen()),
			tostring(target:IsInvulnerable()),
			#modifiers > 0 and table.concat(modifiers, ",") or "-",
			okArmor and type(armor) == "number" and string.format("%.0f", armor) or "-",
			math.floor(target:GetHealth() or 0),
			math.floor(estimate or 0),
			heroesNear or 0
		)
	)
end
-- Our lane creeps at the enemy T4s (#501): count = our lane creeps within TempoRules.BACKDOOR_RADIUS of a live T4 now
-- (each creep once), off[id] = that T4's backdoor protection is off (TempoRules.BackdoorOff: a creep of ours near it
-- now or in the last BACKDOOR_ACTIVATION seconds). Every 0.5s per team, like Push.SampleBuildingDamage.
Push.baseCreeps = {}
function Push.CreepsAtT4(now)
	local team = GetTeam()
	local state = Push.baseCreeps[team]
	if state == nil then
		state = { at = -999, count = 0, off = {}, lastSeen = {} }
		Push.baseCreeps[team] = state
	end
	if now - state.at < 0.5 then
		return state
	end
	state.at = now
	local enemyTeam = GetOpposingTeam()
	local live = {}
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and t4:IsAlive() then
			live[#live + 1] = { id = id, unit = t4, near = 0 }
		end
	end
	local count = 0
	if #live > 0 then
		for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
			if creep ~= nil and not creep:IsNull() and creep:IsAlive() then
				local name = creep:GetUnitName() or ""
				local laneCreep = string.find(name, "creep_goodguys", 1, true) ~= nil
					or string.find(name, "creep_badguys", 1, true) ~= nil
					or string.find(name, "goodguys_siege", 1, true) ~= nil
					or string.find(name, "badguys_siege", 1, true) ~= nil
				if laneCreep then
					local counted = false
					for _, entry in ipairs(live) do
						if GetUnitToUnitDistance(creep, entry.unit) <= TempoRules.BACKDOOR_RADIUS then
							entry.near = entry.near + 1
							if not counted then
								count, counted = count + 1, true
							end
						end
					end
				end
			end
		end
	end
	state.count = count
	state.off = {}
	for _, entry in ipairs(live) do
		if entry.near > 0 then
			state.lastSeen[entry.id] = now
		end
		local seen = state.lastSeen[entry.id]
		state.off[entry.id] = TempoRules.BackdoorOff(entry.near, seen ~= nil and now - seen or nil)
	end
	return state
end

-- Does base-first fit the window (TempoRules.BaseFirstFits)? Once per frame per team. Log: [SHy-PUSH] base-first-check
-- on a change of the answer, and every 10s while it is not "fits".
Push.baseFirstCache = {}
function Push.BaseFirstFit(bot)
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.baseFirstCache[team]
	if cache ~= nil and cache.at == now then
		return cache.fits, cache
	end
	-- Measured only while the team has hit a T4 (the Ancient once both are down) for a full 5s; otherwise the heroes'
	-- estimate (#335, TempoRules.BaseDamageSource).
	local damage = Push.SampleBuildingDamage(now)
	local estimate, heroesNear, raw, rawTarget = Push.EstimateBaseDamage()
	local hittersFor = damage.hittersSince ~= nil and now - damage.hittersSince or 0
	local dmg5s, src = TempoRules.BaseDamageSource(damage.dmg5s, damage.hitters, hittersFor, heroesNear, estimate)
	-- A raw read (the T4 took no damage after its armor) is unknown, never fits (#335, game 102 t=1574:
	-- TempoRules.BaseFirstFits raw). The building it read is logged (Push.LogBaseFirstRaw).
	local rawRead = src == "estimate" and raw == true
	if rawRead then
		src = "estimate-raw"
		Push.LogBaseFirstRaw(bot, rawTarget, estimate, heroesNear)
	end
	local enemyTeam = GetOpposingTeam()
	-- hpLeft: the live T4s and the Ancient (#501: taking both T4s alone does not end the game); towers: each live T4's
	-- HP and whether our creeps keep its backdoor protection off (Push.CreepsAtT4).
	local creeps = Push.CreepsAtT4(now)
	local hpLeft, t4Alive, covered, towers = 0, 0, 0, {}
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and t4:IsAlive() then
			hpLeft = hpLeft + t4:GetHealth()
			t4Alive = t4Alive + 1
			local off = creeps.off[id] == true
			if off then
				covered = covered + 1
			end
			towers[#towers + 1] = { hp = t4:GetHealth(), covered = off }
		end
	end
	local ancient = GetAncient(enemyTeam)
	local ancientHp = ancient ~= nil and ancient:IsAlive() and ancient:GetHealth() or 0
	hpLeft = hpLeft + ancientHp
	local barracksStanding = false
	local barracksHit = false
	for _, id in ipairs({
		Barracks.TopMelee,
		Barracks.TopRanged,
		Barracks.MidMelee,
		Barracks.MidRanged,
		Barracks.BotMelee,
		Barracks.BotRanged,
	}) do
		local rax = GetBarracks(enemyTeam, id)
		if rax ~= nil and rax:IsAlive() then
			barracksStanding = true
			if rax:GetHealth() < rax:GetMaxHealth() then
				barracksHit = true
			end
		end
	end
	local window = KillWindow.WindowLeft()
	-- #501: barracks first unless the window ends the game with our creeps at a T4 (TempoRules.BaseFirstFits base).
	local fits, need, why = TempoRules.BaseFirstFits(hpLeft, dmg5s, window, barracksHit, rawRead, {
		towers = towers,
		ancientHp = ancientHp,
		measured = src == "measured",
		covered = covered,
		barracksStanding = barracksStanding,
	})
	local last = cache
	cache = {
		at = now,
		fits = fits,
		why = why,
		need = need,
		window = window,
		dmg5s = dmg5s,
		src = src,
		estimate = estimate,
		heroesNear = heroesNear,
		hitters = damage.hitters,
		hpLeft = hpLeft,
		t4Alive = t4Alive,
		barracksHit = barracksHit,
		ancientHp = ancientHp,
		creepsAtT4 = creeps.count,
		covered = covered,
		logAt = last ~= nil and last.logAt or -999,
	}
	Push.baseFirstCache[team] = cache
	-- A change to or from "raw" keeps the 10s throttle: the raw read came and went within a second (game 102 t=1574-1575).
	-- A change to "fits" always prints (the window-target and base-first lines are read against it).
	local changed = last == nil or last.why ~= why
	if changed and why ~= "fits" and (why == "raw" or last ~= nil and last.why == "raw") and now < cache.logAt then
		changed = false
	end
	if changed or (why ~= "fits" and now >= cache.logAt) then
		cache.logAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s base-first-check fits=%s why=%s need=%s window=%s dmg5s=%d hpLeft=%d t4=%d barracksHit=%s src=%s est=%d heroesNear=%d hitters=%d ancient=%d creepsAtT4=%d t4Covered=%d rax=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(fits),
				why,
				need ~= nil and string.format("%.0f", need) or "-",
				window ~= nil and string.format("%.0f", window) or "-",
				math.floor(dmg5s),
				math.floor(hpLeft),
				t4Alive,
				tostring(barracksHit),
				src,
				math.floor(estimate),
				heroesNear,
				damage.hitters or 0,
				math.floor(ancientHp),
				creeps.count,
				covered,
				tostring(barracksStanding)
			)
		)
	end
	return fits, cache
end

-- The T4 a base-first push should take (#335, game 102 t=1735: `base-first target=badguys_tower4 need=16 window=42`
-- while the advantage window's lane target stayed `badguys_range_rax_mid`, and the bots walked to the mid barracks for
-- 15s). While the team's last base-first check (Push.BaseFirstFit, within BASE_FIRST_T4_FRESH seconds) answered
-- why=fits, the standing enemy T4 nearest `unit`; else nil. Read by the advantage window's lane target in push.lua
-- (#87's WindowLane, when that PR is in the build: it sets the window's target to this T4 so its T4 filter applies).
Push.BASE_FIRST_T4_FRESH = 2
function Push.BaseFirstT4(unit)
	local cache = Push.baseFirstCache[GetTeam()]
	if
		cache == nil
		or cache.fits ~= true
		or cache.why ~= "fits"
		or DotaTime() - (cache.at or -999) > Push.BASE_FIRST_T4_FRESH
	then
		return nil
	end
	local enemyTeam = GetOpposingTeam()
	local best, bestDistance = nil, math.huge
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and not t4:IsNull() and t4:IsAlive() then
			local distance = unit ~= nil and GetUnitToUnitDistance(unit, t4) or 0
			if distance < bestDistance then
				best, bestDistance = t4, distance
			end
		end
	end
	return best
end
local function getBuildingCost(bot, building, targetLocation)
	if not isAttackableBuilding(building) then
		return math.huge
	end
	local baseCost = 2
	if stringIncludes(building:GetUnitName(), "fillers") then
		-- The fillers after every tower, barracks and the Ancient, and never while a T4 stands, Glyphed or out of
		-- range included (#316, game 099 t=2700: a filler 663 away cost 2.12 and the last T4 2549 away 2.25, so Death
		-- Prophet's lane-done push hit the fillers for 12s while the T4 stood).
		local enemyTeam = GetOpposingTeam()
		local leftT4, rightT4 = GetTower(enemyTeam, Tower.Base1), GetTower(enemyTeam, Tower.Base2)
		baseCost = TempoRules.FillerCost((leftT4 ~= nil and leftT4:IsAlive()) or (rightT4 ~= nil and rightT4:IsAlive()))
		if baseCost == math.huge then
			return baseCost
		end
	elseif isRangedBarracks(building) then
		baseCost = rangedBarracksCost
	elseif isMeleeBarracks(building) then
		baseCost = isExposedMeleeBarracks(building) and rangedBarracksCost or meleeBarracksCost
	elseif isOuterTower(building) then
		baseCost = outerTowerCost
	elseif isTier3Tower(building) then
		baseCost = tier3TowerCost
	elseif isBaseTower(building) then
		-- With two enemy heroes or fewer alive, the base towers and the Ancient come before the barracks (games 096,
		-- 099).
		local enemiesAlive, alliesAlive = 0, 0
		for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
			if IsHeroAlive(pid) then
				enemiesAlive = enemiesAlive + 1
			end
		end
		for _, pid in pairs(GetTeamPlayers(GetTeam()) or {}) do
			if IsHeroAlive(pid) then
				alliesAlive = alliesAlive + 1
			end
		end
		-- Only when the window covers both T4s at the team's measured damage (#316, game 100); otherwise a barracks
		-- that has taken hits is kept (Push.BaseFirstFit, TempoRules.BaseFirstFits). While a barracks stands, only
		-- when the window covers both T4s and the Ancient with our creeps at a T4 (#501).
		local fits = nil
		if enemiesAlive <= TempoRules.BASE_FIRST_ALIVE then
			fits = Push.BaseFirstFit(bot)
			-- A T4 #615's T4 rule refuses is not a base-first pick (game 314 t=2983, Push.BaseFirstT4Refused).
			if fits == true and Push.BaseFirstT4Refused(building, bot) then
				fits = false
			end
		end
		baseCost = TempoRules.BaseTowerCost(baseTowerCost, enemiesAlive, Fu.GetHP(bot), alliesAlive, fits)
	end
	local distance = GetUnitToUnitDistance(bot, building)
	if distance > maxTargetDistance then
		return math.huge
	end
	local distanceCost = distance / 2000
	local targetLocationCost = targetLocation and GetUnitToLocationDistance(building, targetLocation) / 2500 or 0
	return baseCost + 0.35 * distanceCost + 0.2 * targetLocationCost
end
-- [SHy-PUSH] base-first: the push picked a base tower or the Ancient over the barracks because two enemy heroes or
-- fewer are alive (#316, TempoRules.BaseTowerCost). A base tower costs at least baseTowerCost otherwise, so a cheaper
-- one was picked by that rule. Once per 5s per bot.
function Push.LogBaseFirst(bot, building, cost)
	if cost >= baseTowerCost or not isBaseTower(building) or DotaTime() < (bot._baseFirstLogAt or -999) then
		return
	end
	bot._baseFirstLogAt = DotaTime() + 5
	local alive = 0
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			alive = alive + 1
		end
	end
	local check = Push.baseFirstCache[GetTeam()] or {}
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s base-first target=%s alive=%d dist=%d cost=%.2f hp=%.2f why=%s need=%s window=%s dmg5s=%d src=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			(string.gsub(building:GetUnitName(), "npc_dota_", "")),
			alive,
			GetUnitToUnitDistance(bot, building),
			cost,
			Fu.GetHP(bot),
			tostring(check.why or "-"),
			check.need ~= nil and string.format("%.0f", check.need) or "-",
			check.window ~= nil and string.format("%.0f", check.window) or "-",
			math.floor(check.dmg5s or 0),
			tostring(check.src or "-")
		)
	)
end
-- [SHy-PUSH] base-target-pick target= why=rax-first|t4-only|base-first lane= cost= dist= (live game 190, 59:00: Sniper
-- and Drow Ranger hit badguys_tower4 while badguys_range_rax_mid stood, from the "ranged" name match fixed above).
-- Printed when a push picks between a T4 and a standing barracks: a barracks while a T4 is in reach (rax-first), a T4
-- while a barracks stands out of reach (t4-only), or a T4 by base-first's cost (base-first). On a change per bot, else
-- at most every 10s. t4rule: Push.PickT4Refused's answer for the pick (#327, game 335): take | window | no-rax | off for
-- a picked T4, skip when the rule refused a T4 in reach, - otherwise.
function Push.LogBaseTargetPick(bot, lane, building, cost, t4rule)
	if building == nil or Fu.IsMeepoClone(bot) then
		return
	end
	local enemyTeam = GetOpposingTeam()
	local why = nil
	if isBaseTower(building) then
		local raxStanding = false
		for barracksId = 0, 5 do
			local barracks = GetBarracks(enemyTeam, barracksId)
			if barracks ~= nil and barracks:IsAlive() then
				raxStanding = true
				break
			end
		end
		if raxStanding then
			why = cost < baseTowerCost and "base-first" or "t4-only"
		end
	elseif isBarracks(building) then
		for _, towerId in ipairs({ Tower.Base1, Tower.Base2 }) do
			local t4 = GetTower(enemyTeam, towerId)
			if t4 ~= nil and t4:IsAlive() and GetUnitToUnitDistance(bot, t4) <= maxTargetDistance then
				why = "rax-first"
				break
			end
		end
	end
	if why == nil then
		return
	end
	t4rule = t4rule or "-"
	local key = tostring(building:GetUnitName()) .. ":" .. why .. ":" .. t4rule
	local now = DotaTime()
	if bot._baseTargetPickKey == key and now < (bot._baseTargetPickAt or -999) then
		return
	end
	bot._baseTargetPickKey, bot._baseTargetPickAt = key, now + 10
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s base-target-pick target=%s why=%s lane=%s cost=%.2f dist=%d t4rule=%s",
			now,
			ShortHeroName(bot),
			(string.gsub(building:GetUnitName(), "npc_dota_", "")),
			why,
			tostring(lane),
			cost or -1,
			GetUnitToUnitDistance(bot, building),
			t4rule
		)
	)
end
local function pickPushTarget(bot, lane, targetLocation)
	-- Keeps the team's building damage read for the base-first check (#316); at most every 0.5s per team.
	Push.SampleBuildingDamage(DotaTime())
	local playerId = bot:GetPlayerID()
	targetLocks[playerId] = targetLocks[playerId] or {}
	targetLocks[playerId][lane] = targetLocks[playerId][lane] or {}
	local lock = targetLocks[playerId][lane]
	local now = GameTime()
	local lockedTarget = lock.target or nil
	-- In a T4 window on this lane (Push.WindowT4) only a T4, the Ancient or a barracks that has taken hits is a target
	-- (PushRules.T4WindowAllows); a lock on anything else is dropped. A T4 the window took from base-first
	-- (Push.WindowFromBaseFirst) also skips a barracks above 30% HP (#335, game 103; Push.T4WindowAllowsUnit).
	local windowT4 = Push.WindowT4(lane)
	local baseFirstWindow = windowT4 ~= nil and Push.WindowFromBaseFirst(lane)
	local t4Cost = nil
	if lockedTarget ~= nil and windowT4 ~= nil then
		local lockAllowed, lockWhy = Push.T4WindowAllowsUnit(lockedTarget, baseFirstWindow)
		if not lockAllowed then
			if lockWhy == "base-first" then
				Push.LogT4WindowSkip(bot, lane, lockedTarget, windowT4, lockWhy)
			end
			lockedTarget, lock.target, lock.lockUntil = nil, nil, nil
		end
	end
	-- In a fort window (Push.WindowFort, any lane) only the Ancient, unless it still has backdoor protection or a tower
	-- covers the walk to it (Push.FortWindowAllowsUnit); a lock on anything else is dropped.
	local windowFort = Push.WindowFort()
	local fortOpen = windowFort ~= nil and Push.FortOpen(windowFort)
	local fortCost, fortPassWhy = nil, nil
	if
		lockedTarget ~= nil
		and windowFort ~= nil
		and not Push.FortWindowAllowsUnit(bot, windowFort, lockedTarget, fortOpen)
	then
		lockedTarget, lock.target, lock.lockUntil = nil, nil, nil
	end
	-- A lock on a T4 that #615's T4 rule now refuses is dropped too (Push.PickT4Refused; game 335 t=2889).
	if lockedTarget ~= nil and Push.PickT4Refused(lockedTarget, bot, windowT4) then
		lockedTarget, lock.target, lock.lockUntil = nil, nil, nil
	end
	if lockedTarget and isAttackableBuilding(lockedTarget) and now < (lock.lockUntil or 0) then
		return lockedTarget
	end
	local lockedCost = lockedTarget and getBuildingCost(bot, lockedTarget, targetLocation) or math.huge
	local unitState = getUnitState()
	local bestBuilding = nil
	local bestCost = math.huge
	local bestT4Rule, refusedT4 = "-", nil
	for _, building in ipairs(unitState.enemyBuildings) do
		local cost = getBuildingCost(bot, building, targetLocation)
		-- A T4 in reach that #615's T4 rule refuses while a barracks stands is not a pick (game 335 t=2889 and t=3323:
		-- `base-target-pick goodguys_tower4 why=t4-only` with no t4-take line). The window's own T4 keeps its gate.
		local t4Rule = "-"
		if cost < math.huge then
			local refused
			refused, t4Rule = Push.PickT4Refused(building, bot, windowT4)
			if refused then
				refusedT4, cost = building, math.huge
			end
		end
		if windowT4 ~= nil and cost < math.huge then
			local t4Allowed, t4Why = Push.T4WindowAllowsUnit(building, baseFirstWindow)
			if not t4Allowed then
				-- Logged only for a building that would have beaten the T4.
				t4Cost = t4Cost or getBuildingCost(bot, windowT4, targetLocation)
				if cost < t4Cost then
					Push.LogT4WindowSkip(bot, lane, building, windowT4, t4Why)
				end
				cost = math.huge
			end
		end
		local fortWhy = nil
		if windowFort ~= nil and cost < math.huge then
			local fortAllowed
			fortAllowed, fortWhy = Push.FortWindowAllowsUnit(bot, windowFort, building, fortOpen)
			if not fortAllowed then
				-- Logged only for a building that would have beaten the Ancient.
				fortCost = fortCost or getBuildingCost(bot, windowFort, targetLocation)
				if cost < fortCost then
					Push.LogFortWindow(bot, "skip", building, windowFort)
				end
				cost = math.huge
			end
		end
		if cost < bestCost then
			bestBuilding = building
			bestCost = cost
			fortPassWhy = fortWhy
			bestT4Rule = t4Rule
		end
	end
	if bestBuilding ~= nil and fortPassWhy ~= nil and fortPassWhy ~= "fort" then
		Push.LogFortWindow(bot, fortPassWhy, bestBuilding, windowFort)
	end
	if bestBuilding ~= nil then
		-- t4rule=: the picked T4's answer (take / window / no-rax / off), or skip when a refused T4 lost the pick.
		if bestT4Rule == "-" and refusedT4 ~= nil then
			bestT4Rule = "skip"
		end
		Push.LogBaseTargetPick(bot, lane, bestBuilding, bestCost, bestT4Rule)
	end
	if lockedTarget and isAttackableBuilding(lockedTarget) then
		if bestBuilding and bestCost + switchTargetMargin < lockedCost then
			lock.target = bestBuilding
			lock.lockUntil = now + targetLockSeconds
			Push.LogBaseFirst(bot, bestBuilding, bestCost)
			return bestBuilding
		else
			lock.lockUntil = now + 0.6
			return lockedTarget
		end
	end
	if bestBuilding then
		lock.target = bestBuilding
		lock.lockUntil = now + targetLockSeconds
		Push.LogBaseFirst(bot, bestBuilding, bestCost)
		return bestBuilding
	end
	lock.target = nil
	lock.lockUntil = nil
	-- Nothing allowed can be hit right now (the T4 Glyphed or backdoor-protected): the window's T4 stays the target, so
	-- the lane-done check does not walk the bot 3000-4000 back to the lane front.
	if windowT4 ~= nil then
		return windowT4
	end
	-- The same for an open Ancient in a fort window (out of reach, unseen or Glyphed for a moment).
	if windowFort ~= nil and fortOpen then
		return windowFort
	end
	return nil
end
laneTargetCache = {}
-- The T4 window (#12, game 101 18:12-35:32: the T4s stood 17 minutes after the mid barracks fell). At t=1499, in a
-- dead2 window on mid whose target was badguys_tower4, all five bots took `lane-done target=badguys_tower3_bot` 1600-2500
-- away: with three enemies alive the T4 had its normal cost and the bottom T3 was cheaper. Now, while the advantage
-- window's lane target on this lane is a T4, or a running strength push's target is (Push.StrengthLaneHint), that T4
-- is returned; else nil, and the second value names the window (adv / strength).
function Push.WindowT4(lane)
	local adv = advantageByTeam[GetTeam()]
	if
		adv ~= nil
		and adv.desire ~= nil
		and DotaTime() - (adv.at or -999) <= 2
		and adv.lane == lane
		and Push.IsBuildingStanding(adv.laneTarget)
		and PushRules.IsT4Name(adv.laneTarget:GetUnitName())
		and not Push.T4EndHeld(adv)
	then
		return adv.laneTarget, "adv"
	end
	-- A strength push's T4 only on a lane whose T3 is down, and not while a T4 window's end is held (live game 56070de
	-- fix: the T4 window walked up a lane past its live T3).
	local hintLane, hintTarget = Push.StrengthLaneHint({})
	if hintLane == lane and Push.IsBuildingStanding(hintTarget) and PushRules.IsT4Name(hintTarget:GetUnitName()) then
		local lanes = Push.EnemyT3Info()
		if lanes[lane] ~= nil and lanes[lane].t3Down and not Push.T4EndHeld(adv) then
			return hintTarget, "strength"
		end
	end
	return nil
end
-- The fort window (#12, game 102 t=1827: `window-lane lane=3 ... target=badguys_fort`, and the same second every
-- pusher's pickPushTarget on lane 2 went for badguys_tower3_top 1700 away). While the advantage window's lane target is
-- the Ancient, the Ancient is returned on every lane (it is every lane's last building, and the pushers' lane was not
-- yet the window lane); else nil. A strength push on the Ancient alone does not count: it runs with every enemy alive,
-- where the barracks may come first (#316, TempoRules.BaseTowerCost).
function Push.WindowFort()
	local adv = advantageByTeam[GetTeam()]
	if
		adv ~= nil
		and adv.desire ~= nil
		and DotaTime() - (adv.at or -999) <= 2
		and Push.IsBuildingStanding(adv.laneTarget)
		and PushRules.IsFortName(adv.laneTarget:GetUnitName())
	then
		return adv.laneTarget
	end
	return Push.WindowFortNoT4(adv)
end
-- No enemy T4 stands: the Ancient is the window's target at once (game 104 fix 4: at 37:15 the last T4 fell, the
-- window's target was still that T4's handle until WindowLane picked again, Push.WindowT4 and Push.WindowFort both read
-- nil, and Death Prophet started a finish-tower on the tower3_mid she had skipped 4s before). With both T4s down the
-- target stays the Ancient for the rest of the window (game 104 fix 5). Sets the window's lane target to it. Line (per
-- team, on the change): [SHy-PUSH] window-target why=no-t4 lane= was= target= from=.
-- via= (game 105 fix A.7): fort-read (Push.WindowFort found another target) or lane-pick (WindowLane's re-pick).
function Push.EnemyT4Standing()
	local enemy = GetOpposingTeam()
	return Push.IsBuildingStanding(GetTower(enemy, TOWER_BASE_1))
		or Push.IsBuildingStanding(GetTower(enemy, TOWER_BASE_2))
end
local function LogWindowNoT4(adv, was, ancient, via)
	local wasName = "-"
	if was ~= nil and not was:IsNull() then
		pcall(function()
			wasName = (string.gsub(was:GetUnitName(), "npc_dota_", ""))
		end)
	end
	local bot = GetBot()
	if bot ~= nil and not Fu.IsMeepoClone(bot) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-target why=no-t4 lane=%s was=%s target=%s from=%s via=%s",
				DotaTime(),
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				tostring(adv.lane),
				wasName,
				(string.gsub(ancient:GetUnitName(), "npc_dota_", "")),
				ShortHeroName(bot),
				via
			)
		)
	end
end
function Push.WindowFortNoT4(adv)
	if adv == nil or adv.desire == nil or DotaTime() - (adv.at or -999) > 2 then
		return nil
	end
	if Push.EnemyT4Standing() then
		return nil
	end
	local ancient = GetAncient(GetOpposingTeam())
	if not Push.IsBuildingStanding(ancient) then
		return nil
	end
	LogWindowNoT4(adv, adv.laneTarget, ancient, "fort-read")
	adv.laneTarget, adv.baseFirstTarget = ancient, nil
	return ancient
end
-- WindowLane's re-pick when the window's target fell (#12, game 105 fix A.7: at t=1941 the last T4 fell, the
-- target-down re-pick on lane 2 took badguys_fort itself, so Push.WindowFort returned it before Push.WindowFortNoT4 ran
-- and window-target why=no-t4 never printed; the window-lane line prints only for a new lane). With no enemy T4
-- standing: a pick that is the Ancient prints the no-t4 line (via=lane-pick); any other pick (a tier 3 on another lane)
-- becomes the Ancient through Push.WindowFortNoT4, which prints it.
function Push.WindowPickNoT4(adv, prevTarget)
	if adv == nil or Push.EnemyT4Standing() then
		return
	end
	local picked = adv.laneTarget
	if Push.IsBuildingStanding(picked) and PushRules.IsFortName(picked:GetUnitName()) then
		if prevTarget ~= picked then
			LogWindowNoT4(adv, prevTarget, picked, "lane-pick")
		end
		return
	end
	Push.WindowFortNoT4(adv)
end
-- The Ancient can be hit: not invulnerable (a T4 standing) and no backdoor protection. Read on a building that may be
-- unseen (Fu.CanBeAttacked needs it seen).
function Push.FortOpen(ancient)
	return Push.IsBuildingStanding(ancient) and not ancient:IsInvulnerable() and not Push.HasBackdoorOnly(ancient)
end
-- PushRules.FortWindowAllows for a building handle: allowed, why. A tower blocks when its attack range covers the
-- straight walk from the bot to the Ancient (PushRules.BlocksPath).
function Push.FortWindowAllowsUnit(bot, ancient, building, fortOpen)
	if building == nil or building:IsNull() then
		return false, "skip"
	end
	local name = building:GetUnitName()
	local blocks = false
	if fortOpen and not PushRules.IsFortName(name) and string.find(name, "tower", 1, true) ~= nil then
		local from, to, at = bot:GetLocation(), ancient:GetLocation(), building:GetLocation()
		blocks = PushRules.BlocksPath(from.x, from.y, to.x, to.y, at.x, at.y, building:GetAttackRange())
	end
	return PushRules.FortWindowAllows({ name = name, ancientOpen = fortOpen, blocksPath = blocks })
end
-- [SHy-PUSH] fort-window-skip: a building the fort window kept the push off (it would have cost less than the Ancient);
-- fort-window-pass why=backdoor|blocks: a building it let through. Once per 5s per bot and kind.
function Push.LogFortWindow(bot, verdict, building, ancient)
	bot._fortWindowLogAt = bot._fortWindowLogAt or {}
	if DotaTime() < (bot._fortWindowLogAt[verdict] or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._fortWindowLogAt[verdict] = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s fort-window-%s %s=%s dist=%d ancDist=%d",
			DotaTime(),
			ShortHeroName(bot),
			verdict == "skip" and "skip" or ("pass why=" .. verdict),
			verdict == "skip" and "skipped" or "target",
			(string.gsub(building:GetUnitName(), "npc_dota_", "")),
			math.floor(GetUnitToUnitDistance(bot, building)),
			math.floor(GetUnitToUnitDistance(bot, ancient))
		)
	)
end
-- In a T4 window on this lane: the hero's distance to the nearest standing T4 (PushRules.HitHeroBehindTower's
-- t4WindowDist), else nil.
function Push.T4WindowHeroDistance(hero, lane)
	if Push.WindowT4(lane) == nil then
		return nil
	end
	local enemyTeam = GetOpposingTeam()
	local best = nil
	for _, towerId in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, towerId)
		if Push.IsBuildingStanding(t4) then
			local distance = GetUnitToUnitDistance(hero, t4)
			if best == nil or distance < best then
				best = distance
			end
		end
	end
	return best
end
-- PushRules.T4WindowAllows for a handle: allowed, why ("t4-window" when skipped). baseFirst: the window's T4 came from
-- base-first (Push.WindowFromBaseFirst): then also #335's TempoRules.BaseFirstWindowAllows (a T4, the Ancient, or a
-- barracks under 30% HP; game 103 31:55-32:14: Lina and Death Prophet hit a scratched melee_rax_top). Without #335 in
-- the build that rule is missing and only the T4 window's applies.
function Push.T4WindowAllowsUnit(building, baseFirst)
	if building == nil or building:IsNull() then
		return false, "t4-window"
	end
	local name, hpRatio = building:GetUnitName(), building:GetHealth() / math.max(1, building:GetMaxHealth())
	if not PushRules.T4WindowAllows(name, hpRatio) then
		return false, "t4-window"
	end
	if baseFirst and TempoRules.BaseFirstWindowAllows ~= nil then
		local allowed, why = TempoRules.BaseFirstWindowAllows(name, hpRatio)
		if not allowed then
			return false, why
		end
	end
	return true, nil
end
-- [SHy-PUSH] finish-tower-skip why=fort-window|t4-window: the finish-tower push (0.9 whatever the caps) left a tower
-- the window keeps the push off (#12, game 103). Once per 5s per bot.
function Push.LogFinishTowerSkip(bot, lane, tower, why)
	if DotaTime() < (bot._finishTowerSkipLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._finishTowerSkipLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s finish-tower-skip why=%s lane=%s tower=%s towerHp=%d dist=%d",
			DotaTime(),
			ShortHeroName(bot),
			why,
			tostring(lane),
			(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
			tower:GetHealth(),
			math.floor(GetUnitToUnitDistance(bot, tower))
		)
	)
end
-- The window's T4 on this lane came from base-first (Push.WindowBaseFirstT4 set it and it is still the target).
function Push.WindowFromBaseFirst(lane)
	local adv = advantageByTeam[GetTeam()]
	return adv ~= nil
		and adv.lane == lane
		and adv.baseFirstTarget ~= nil
		and adv.baseFirstTarget == adv.laneTarget
		and Push.IsBuildingStanding(adv.baseFirstTarget)
end
-- [SHy-PUSH] t4-window-skip: a building the T4 window kept the push off (it would have cost less than the T4). why=
-- t4-window, or base-first (#335's rule in a base-first window). Once per 5s per bot.
function Push.LogT4WindowSkip(bot, lane, building, windowT4, why)
	if DotaTime() < (bot._t4WindowSkipLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._t4WindowSkipLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s t4-window-skip lane=%s skipped=%s t4=%s dist=%d t4Dist=%d why=%s hp=%.2f",
			DotaTime(),
			ShortHeroName(bot),
			tostring(lane),
			(string.gsub(building:GetUnitName(), "npc_dota_", "")),
			(string.gsub(windowT4:GetUnitName(), "npc_dota_", "")),
			math.floor(GetUnitToUnitDistance(bot, building)),
			math.floor(GetUnitToUnitDistance(bot, windowT4)),
			tostring(why or "t4-window"),
			building:GetHealth() / math.max(1, building:GetMaxHealth())
		)
	)
end
-- The distance PushThink's walk to the lane front reads. A lane with none of its own buildings left (T3 and both
-- barracks down) picks another lane's building or the T4s; walking back to this lane's own front then undoes the
-- approach every 2s (#12, game 071 47:20-47:41: five Radiant bots alternated between Dire's mid melee barracks and the
-- top lane front, and nobody hit it). With PushRules.FrontWalk "lane-done" it returns 0 (no walk) and logs
-- [SHy-PUSH] lane-done; else the real distance.
local function LaneDoneFrontDistance(bot, lane, laneFront)
	local distanceToFront = GetUnitToLocationDistance(bot, laneFront)
	local tier = distanceToFront > 2000 and Push.GetLaneBuildingTier(lane) or 0
	-- A T4 window on this lane counts as a done lane (#335, game 102 t=1736-1737: with the window on the Dire T4 and
	-- the mid barracks standing, `step=to-front` walked Lina and Earth Spirit 3600-4000 back to our wave).
	if distanceToFront > 2000 and tier < 4 and Push.WindowT4(lane) ~= nil then
		tier = 4
	end
	local target = tier >= 4 and pickPushTarget(bot, lane, nil) or nil
	local walk = PushRules.FrontWalk({
		distanceToFront = distanceToFront,
		recentlyHit = bot:WasRecentlyDamagedByAnyHero(3),
		laneTier = tier,
		hasTarget = target ~= nil,
	})
	if walk ~= "lane-done" then
		return distanceToFront
	end
	LaneDoneStart(bot, lane, target)
	if DotaTime() >= (bot._laneDoneLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._laneDoneLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s lane-done lane=%s target=%s dist=%d front=%d",
				DotaTime(),
				ShortHeroName(bot),
				tostring(lane),
				tostring(target:GetUnitName()),
				math.floor(GetUnitToUnitDistance(bot, target)),
				math.floor(distanceToFront)
			)
		)
	end
	return 0
end
-- A hero the enemy tower covers is not the push's hero target (#12, game 068 16:52-16:58: `step=hit-hero` walked
-- Clinkz past Radiant's mid T2 toward Alchemist behind it; push is exempt from the tower stop rules, so only attack
-- mode stopped him at 29% HP next to the tower and he died). PushRules.HitHeroBehindTower; [SHy-PUSH] hit-hero-skip.
-- Every enemy tower that we see, standing (invulnerable ones too: a T4 shoots while protected), with its location, attack
-- range and tier, once per frame per team (Push.CoveringTower).
Push.enemyTowersCache = {}
function Push.EnemyTowersSeen()
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.enemyTowersCache[team]
	if cache ~= nil and cache.at == now then
		return cache.list
	end
	local list = {}
	local enemy = GetOpposingTeam()
	for towerId = Tower.Top1, Tower.Base2 do
		local tower = GetTower(enemy, towerId)
		if Push.IsBuildingStanding(tower) and tower:CanBeSeen() then
			local location = tower:GetLocation()
			local okRange, range = pcall(function()
				return tower:GetAttackRange()
			end)
			list[#list + 1] = {
				unit = tower,
				x = location.x,
				y = location.y,
				range = okRange and type(range) == "number" and range > 0 and range or nil,
				tier = PushRules.TowerTier(tower:GetUnitName()),
			}
		end
	end
	Push.enemyTowersCache[team] = { at = now, list = list }
	return list
end
-- The enemy tower that covers this chase (PushRules.CoveringTower, game 122 fix), or nil. No tower: one line per bot
-- every 5s while a tower stands within HIT_HERO_CLEAR_LOG of the target or its walk:
-- [SHy-PUSH] hit-hero-clear why=clear|in-front target= tower= near= towers=.
Push.HIT_HERO_CLEAR_LOG = 2000
function Push.CoveringTower(bot, enemyHero)
	local towers = Push.EnemyTowersSeen()
	local botLoc, targetLoc = bot:GetLocation(), enemyHero:GetLocation()
	local index, why, nearest = PushRules.CoveringTower(towers, botLoc.x, botLoc.y, targetLoc.x, targetLoc.y)
	if index ~= nil then
		return towers[index].unit
	end
	local info = nearest ~= nil and towers[nearest] or nil
	if info ~= nil and DotaTime() >= (bot._hitHeroClearLogAt or -999) and not Fu.IsMeepoClone(bot) then
		local targetToTower = math.sqrt((info.x - targetLoc.x) ^ 2 + (info.y - targetLoc.y) ^ 2)
		local pathToTower = PushRules.PointToSegment(info.x, info.y, botLoc.x, botLoc.y, targetLoc.x, targetLoc.y)
		local near = math.min(targetToTower, pathToTower)
		if near <= Push.HIT_HERO_CLEAR_LOG then
			bot._hitHeroClearLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s hit-hero-clear why=%s target=%s tower=%s near=%d reach=%d towers=%d",
					DotaTime(),
					ShortHeroName(bot),
					why,
					ShortHeroName(enemyHero),
					(string.gsub(info.unit:GetUnitName(), "npc_dota_", "")),
					math.floor(near),
					math.floor((info.range or PushRules.T3_REACH) + 150),
					#towers
				)
			)
		end
	end
	return nil
end
local function HeroCoveredByTower(bot, enemyHero, alliesNear, enemiesNear, lane)
	-- Every enemy tower in reach of the target or the walk, not only the nearest one; an invulnerable T4 counts (game
	-- 122 fix: Fu.IsValidBuilding refused it, so a chase under the T4s returned here with no line).
	local tower = Push.CoveringTower(bot, enemyHero)
	if tower == nil then
		return false
	end
	local botLoc, targetLoc, towerLoc = bot:GetLocation(), enemyHero:GetLocation(), tower:GetLocation()
	local reach = tower:GetAttackRange() + 150
	local targetToTower = GetUnitToUnitDistance(enemyHero, tower)
	local pathToTower = PushRules.PointToSegment(towerLoc.x, towerLoc.y, botLoc.x, botLoc.y, targetLoc.x, targetLoc.y)
	local botToTarget = GetUnitToUnitDistance(bot, enemyHero)
	local botToTower = GetUnitToUnitDistance(bot, tower)
	-- Cheap geometry first: the rest is read only for a hero the tower covers.
	if targetToTower > reach and pathToTower > reach or botToTarget <= botToTower then
		return false
	end
	-- Enemies who can respond: alive and not seen (in the last 5s) more than 3000 from the target.
	local responders = 0
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			local far = seen ~= nil
				and (seen.time_since_seen or 99) <= 5
				and GetUnitToLocationDistance(enemyHero, seen.location) > 3000
			if not far then
				responders = responders + 1
			end
		end
	end
	-- Our heroes on the chase (within 1200 of this bot) and their damage on the target over 3s.
	local chasers, damage3s = 0, 0
	for _, ally in ipairs(Fu.GetAlliesNearLoc(botLoc, 1200) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			chasers = chasers + 1
			local okDamage, estimate = pcall(function()
				return ally:GetEstimatedDamageToTarget(true, enemyHero, 3.0, DAMAGE_TYPE_ALL)
			end)
			damage3s = damage3s + (okDamage and type(estimate) == "number" and estimate or 0)
		end
	end
	local travel = math.max(0, botToTarget - bot:GetAttackRange()) / math.max(100, bot:GetCurrentMovementSpeed())
	local killTime = travel + enemyHero:GetHealth() / math.max(1, damage3s / 3)
	-- The tower's hits on this bot per second (its attack after our armor).
	local okTower, towerDps = pcall(function()
		return bot:GetActualIncomingDamage(tower:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
			/ math.max(0.5, tower:GetSecondsPerAttack())
	end)
	-- Plus the enemy heroes seen within 1200 of the target, the target included (game 099 16:20: survive 5.5-8.3
	-- counted the tower only, against four defenders; three chasers died). Their own 3s estimate on this bot.
	local heroDps = 0
	for _, enemy in ipairs(Fu.GetEnemiesNearLoc(targetLoc, 1200) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local okHero, estimate = pcall(function()
				return enemy:GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_ALL)
			end)
			if okHero and type(estimate) == "number" and estimate > 0 then
				heroDps = heroDps + estimate / 3
			end
		end
	end
	local towerPart = okTower and type(towerDps) == "number" and towerDps or 150
	local surviveTime = bot:GetHealth() / math.max(1, towerPart + heroDps)
	local adv = advantageByTeam[GetTeam()]
	local towerTarget = tower:GetAttackTarget()
	local creepsTanking = false
	if towerTarget ~= nil and towerTarget ~= bot and not towerTarget:IsHero() then
		-- Our lane creeps inside the tower's range, from the bot's own list (a tower handle's own lists are untested).
		local inRange = 0
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
			if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= tower:GetAttackRange() + 100 then
				inRange = inRange + 1
			end
		end
		creepsTanking = inRange >= 3
	end
	local towerName = tower:GetUnitName()
	local towerLaneName = string.match(towerName, "_(%a+)$")
	local laneNames = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
	local skip, why = PushRules.HitHeroBehindTower({
		towerTier = PushRules.TowerTier(towerName),
		otherLane = towerLaneName ~= nil and laneNames[lane] ~= nil and towerLaneName ~= laneNames[lane],
		targetToTower = targetToTower,
		pathToTower = pathToTower,
		towerRange = tower:GetAttackRange(),
		botToTarget = botToTarget,
		botToTower = botToTower,
		towerHp = tower:GetHealth() / math.max(1, tower:GetMaxHealth()),
		creepsTanking = creepsTanking,
		fightOurs = alliesNear >= enemiesNear + 1,
		advantage = adv ~= nil and adv.desire ~= nil,
		t4WindowDist = adv ~= nil and adv.desire ~= nil and Push.T4WindowHeroDistance(enemyHero, lane) or nil,
		responders = responders,
		chasers = chasers,
		killTime = killTime,
		surviveTime = surviveTime,
	})
	-- A covered hero taken anyway: one line on why (the 33:30 kind of chase).
	if not skip and DotaTime() >= (bot._hitHeroTakeLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._hitHeroTakeLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s hit-hero-take why=%s target=%s responders=%d chasers=%d kill=%.1f survive=%.1f heroDps=%d towerDps=%d path=%d",
				DotaTime(),
				ShortHeroName(bot),
				why,
				ShortHeroName(enemyHero),
				responders,
				chasers,
				killTime,
				surviveTime,
				math.floor(heroDps),
				math.floor(towerPart),
				math.floor(pathToTower)
			)
		)
	end
	if skip and DotaTime() >= (bot._hitHeroSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._hitHeroSkipLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s hit-hero-skip why=%s target=%s tower=%s lane=%s targetToTower=%d botToTower=%d botToTarget=%d towerHp=%.2f path=%d responders=%d chasers=%d kill=%.1f survive=%.1f heroDps=%d towerDps=%d",
				DotaTime(),
				ShortHeroName(bot),
				why,
				ShortHeroName(enemyHero),
				tostring(tower:GetUnitName()),
				tostring(lane),
				math.floor(GetUnitToUnitDistance(enemyHero, tower)),
				math.floor(GetUnitToUnitDistance(bot, tower)),
				math.floor(GetUnitToUnitDistance(bot, enemyHero)),
				tower:GetHealth() / math.max(1, tower:GetMaxHealth()),
				math.floor(pathToTower),
				responders,
				chasers,
				killTime,
				surviveTime,
				math.floor(heroDps),
				math.floor(towerPart)
			)
		)
	end
	return skip
end
local function getAllyLaneTower(team, lane)
	local towerIds = lane == Lane.Top and { 0, 3, 6 } or (lane == Lane.Mid and { 1, 4, 7 } or { 2, 5, 8 })
	for _, towerId in ipairs(towerIds) do
		local tower = GetTower(team, towerId)
		if tower and tower:IsAlive() then
			return tower
		end
	end
	return nil
end
-- #12 (game 050, 12:50): Ringmaster and Clinkz walked past Radiant's mid T1 in push mode and nothing said why.
-- Which branch of PushThink ran, toward which unit or point, near an enemy tower (within 1600). Printed when the
-- branch changes (at most every 2s), else every 5s.
local function LogPushStep(bot, lane, step, unit, location)
	local now = DotaTime()
	if now < (bot._pushStepAnyAt or -999) or step == bot._pushStepLast and now < (bot._pushStepLogAt or -999) then
		return
	end
	if #(bot:GetNearbyTowers(1600, true) or {}) == 0 then
		bot._pushStepAnyAt = now + 1
		return
	end
	bot._pushStepLast = step
	bot._pushStepAnyAt = now + 2
	bot._pushStepLogAt = now + 5
	local to = location or (unit ~= nil and unit:GetLocation()) or bot:GetLocation()
	local at = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s step=%s lane=%d target=%s dist=%d at=%d,%d to=%d,%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			step,
			lane,
			unit ~= nil and (string.gsub(unit:GetUnitName(), "npc_dota_", "")) or "none",
			math.floor(GetUnitToLocationDistance(bot, to)),
			math.floor(at.x),
			math.floor(at.y),
			math.floor(to.x),
			math.floor(to.y)
		)
	)
end
function Push.PushThink(bot, lane)
	-- The lane this bot last pushed: a window-end walk home goes to our tower on it (FarmMode.WindowEndHome, #87).
	bot._pushThinkLane, bot._pushThinkAt = lane, DotaTime()
	if Fu.CanNotUseAction(bot) then
		return
	end
	-- A forced push order (#222): a far bot TPs first when that is clearly faster (game 077: they walked).
	if HumanOrders.TravelThink(bot, "push", lane) then
		return
	end
	if Fu.TryDropTowerAggro(bot) then
		return
	end
	-- The T4 window's end pulls every pusher out; no step under a live T3 in a T4 window (live game 56070de fix).
	if Push.T4PullOutThink(bot, lane) then
		return
	end
	if Fu.TryDenyTower(bot) then
		return
	end
	if Fu.TryDenyAllyHero(bot) then
		return
	end
	local enemyFountainTpPoint = GetTeam() == Team.Radiant and direFountainTpPoint or radiantFountainTpPoint
	local botUnit = bot
	if getLocationToLocationDistance(bot:GetLocation(), enemyFountainTpPoint) < 1500 then
		botUnit._fountainRetreatUntil = DotaTime() + 4
		local allyLaneCreeps = bot:GetNearbyLaneCreeps(1600, false)
		if allyLaneCreeps and #allyLaneCreeps >= 1 then
			local lastCreepLocation = allyLaneCreeps[#allyLaneCreeps]:GetLocation()
			botUnit._fountainRetreatLoc = Fu.AdjustLocationWithOffsetTowardsFountain(lastCreepLocation, 200)
		else
			botUnit._fountainRetreatLoc = GetLaneFrontLocation(GetTeam(), lane, -500)
		end
	end
	if botUnit._fountainRetreatUntil and DotaTime() <= botUnit._fountainRetreatUntil then
		if bot:WasRecentlyDamagedByAnyHero(1) then
		elseif botUnit._fountainRetreatLoc and GetUnitToLocationDistance(bot, botUnit._fountainRetreatLoc) > 300 then
			bot:Action_MoveToLocation(botUnit._fountainRetreatLoc)
			return
		else
			botUnit._fountainRetreatUntil = 0
		end
	end
	-- Finish hold (FinishHoldDesire, #12 game 072): hit the tower, not creeps 1000+ away.
	do
		local hold = bot._finishHold
		if
			hold ~= nil
			and hold.lane == lane
			and DotaTime() - (bot._finishHoldActiveAt or -999) <= 1
			and Fu.IsValidBuilding(hold.tower)
			and hold.tower:IsAlive()
			and Fu.CanBeAttacked(hold.tower)
		then
			bot:Action_AttackUnit(hold.tower, true)
			return
		end
		-- An enemy tower with the Glyph (#12, game 074): wait at it instead of the lane-front step back below. Not while
		-- gathering below their high ground (the gather block next).
		local gather = bot._hgGatherActive
		local gathering = gather ~= nil and gather.lane == lane and DotaTime() - (gather.at or -999) <= 1
		if not gathering and GlyphWaitThink(bot, lane) then
			return
		end
	end
	-- A lone bot pulled out of an ended high-ground gather (Push.HgGatherEnded): walk back to our tower on this lane.
	do
		local pull = bot._hgPullOut
		if pull ~= nil and pull.lane == lane and DotaTime() - (pull.activeAt or -999) <= 1 then
			bot:Action_MoveToLocation(pull.to)
			return
		end
	end
	-- Gathering below the enemy high ground (#12 hg-gather, set by Push.GetPushDesireHelper this think): walk to the
	-- spot and wait there, hitting creeps in range, until enough allies are there. Before the walk to the lane front,
	-- which at their T4s is inside their base.
	do
		local gather = bot._hgGatherActive
		if
			gather ~= nil
			and gather.lane == lane
			and gather.spot ~= nil
			and DotaTime() - (gather.at or -999) <= 1
			and not bot:WasRecentlyDamagedByAnyHero(1)
		then
			-- Waiting for the group: hit a wave on it, farm a camp near the spot, or step out of the creeps' range
			-- (Push.GatherAct); the group's "go" ends the gather and the push takes over.
			if Push.GatherAct(bot, "gather", gather.spot) then
				return
			end
			if GetUnitToLocationDistance(bot, gather.spot) > 350 then
				bot:Action_MoveToLocation(gather.spot)
				return
			end
			local creeps = bot:GetNearbyLaneCreeps(math.min(bot:GetAttackRange() + 150, 1600), true) or {}
			if #creeps > 0 and Fu.IsValid(creeps[1]) and Fu.CanBeAttacked(creeps[1]) then
				bot:Action_AttackUnit(creeps[1], true)
			end
			return
		end
	end
	-- Alone, joining this lane's push group (Push.GetPushDesireHelper this think, PushRules.AloneGate): walk to where
	-- the group stands, not to the lane front alone. Within 1200 of them the normal push takes over (the helper prints
	-- push-join-arrived once 2+ allies are within 1600). Line: push-gate why=alone-join (every 6s while walking).
	do
		local join = bot._pushJoin ~= nil and bot._pushJoin[lane] or nil
		if join ~= nil and join.spot ~= nil and DotaTime() - (join.at or -999) <= 1 then
			local dist = GetUnitToLocationDistance(bot, join.spot)
			if dist > 1200 and not bot:WasRecentlyDamagedByAnyHero(1) then
				join.walked = true
				-- One line per bot every 6s while it walks (it is in this lane's push mode here, so the join took effect).
				if DotaTime() >= (bot._aloneJoinLogAt or -999) and not Fu.IsMeepoClone(bot) then
					bot._aloneJoinLogAt = DotaTime() + 6
					local modeDesire = bot:GetActiveModeDesire()
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s push-gate lane=%s why=alone-join group=%d atFront=%d dist=%d age=%.0f desire=%.2f",
							DotaTime(),
							ShortHeroName(bot),
							tostring(lane),
							join.group or 0,
							join.atFront or 0,
							math.floor(dist),
							join.age or 0,
							type(modeDesire) == "number" and modeDesire or 0
						)
					)
				end
				bot:Action_MoveToLocation(join.spot)
				Push.NoteOrder(bot, "alone-join")
				return
			end
		end
	end
	-- A bot whose low-HP retreat TP is held does not hit: it holds out of the towers' reach (Push.RetreatTpHeldThink).
	if Push.RetreatTpHeldThink(bot, lane) then
		return
	end
	-- A bot whose heal trip was held stays out of the towers' reach (Push.HealTripHeldThink), before any held step.
	if Push.HealTripHeldThink(bot, lane) then
		return
	end
	-- A window whose outer tower is far or unseen: the group walks to it when it would take it (#405 game 236,
	-- Push.WindowAdvanceThink), before the walk back to our lane front below.
	if Push.WindowAdvanceThink(bot, lane) then
		return
	end
	-- The last push step holds PushRules.STEP_HOLD_SECONDS while nothing changes (Push.StepHoldThink): the steps below
	-- alternated every few seconds at the enemy T4 with no enemy near (game 101 t=1109-1120, 1503-1514).
	if Push.StepHoldThink(bot, lane) then
		return
	end
	-- The push's T4 in reach with no enemy hero near: hit it (Push.T4DirectHitThink).
	if Push.T4DirectHitThink(bot, lane) then
		return
	end
	do
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
		-- 0 while the lane is done and its target is in reach (LaneDoneFrontDistance), so the walk below doesn't run.
		local distanceToFront = LaneDoneFrontDistance(bot, lane, laneFront)
		-- #324: no walk back right after a tower step-out or in a window at its target (Push.FrontWalkHoldThink).
		local frontHold = distanceToFront > 2000 and Push.FrontWalkHoldThink(bot, lane, distanceToFront) or nil
		if frontHold == "held" then
			return
		elseif frontHold == "push" then
			distanceToFront = 0
		end
		if distanceToFront > 2000 and not bot:WasRecentlyDamagedByAnyHero(3) then
			LogPushStep(bot, lane, "to-front", nil, laneFront)
			bot:Action_MoveToLocation(add(laneFront, RandomVector(100)))
			Push.NoteOrder(bot, "to-front")
			return
		end
	end
	autoCleanupCache()
	local gameState = getGlobalGameState()
	local locationState = getGlobalLocationState()
	local botState = getBotState(bot)
	local botLocation = botState.location
	local alliesNearBot = getCachedAlliesNearLoc(botLocation, 1600)
	local enemiesNearBot = getCachedEnemiesNearLoc(botLocation, 1600)
	local attackRange = botState.attackRange
	local hpRatio = botState.hp
	local laneFrontOffset = math.min(hpRatio, 0.7) * 1000 - 700 + RemapValClamped(attackRange, 300, 700, 0, -600)
	local enemyTowers = botState.nearbyTowers
	local allyLaneCreeps = botState.nearbyLaneCreeps
	if #alliesNearBot < #enemiesNearBot or Push.IsAnyTargetBackdooredAt(bot, lane) then
		local maxEnemyRange = 0
		for _, enemyHero in ipairs(enemiesNearBot) do
			if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				local enemyRange = enemyHero:GetAttackRange()
				if enemyRange > maxEnemyRange then
					maxEnemyRange = enemyRange
				end
			end
		end
		laneFrontOffset = -1000 - maxEnemyRange
	end
	local targetLocation = GetLaneFrontLocation(gameState.team, lane, laneFrontOffset)
	local ourFountainTpPoint = gameState.team == Team.Radiant and radiantFountainTpPoint or direFountainTpPoint
	if getLocationToLocationDistance(targetLocation, ourFountainTpPoint) < 3000 then
		local allyTower = getAllyLaneTower(gameState.team, lane)
		if allyTower then
			targetLocation = allyTower:GetLocation()
		else
			targetLocation = GetLaneFrontLocation(gameState.team, lane, 0)
		end
	end
	local botDistanceToFountain = getLocationToLocationDistance(botLocation, ourFountainTpPoint)
	local targetDistanceToFountain = getLocationToLocationDistance(targetLocation, ourFountainTpPoint)
	if botDistanceToFountain > targetDistanceToFountain + 500 then
		if #allyLaneCreeps >= 2 or #alliesNearBot >= 3 then
			targetLocation = botLocation
		end
	end
	if
		not botState.distanceToTargetLoc
		or math.abs(botState.distanceToTargetLoc - GetUnitToLocationDistance(bot, targetLocation)) > 50
	then
		getBotState(bot, targetLocation)
	end
	if
		Fu.IsValidBuilding(enemyTowers[1])
		and (enemyTowers[1]:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(#allyLaneCreeps <= 2 and 4 or 2))
	then
		local safeDistance = enemyTowers[1]:GetAttackRange() + 200
		local shouldStepOut = false
		-- Also step out when an attack order on an allied creep failed to move the tower's aggro
		-- in the last 6s (ability_item_usage_generic DeflectTowerAggro).
		if hpRatio < 0.6 or DotaTime() < (bot._deaggroFailedAt or -99) + 6 then
			shouldStepOut = true
		else
			-- Attacks per second is 1 / GetSecondsPerAttack(); GetAttackSpeed() is a multiplier (about 1), not a rate
			-- (cursor review fix A.9, the error 892011c1 fixed in the Glyph leave).
			local towerDamage = enemyTowers[1]:GetAttackDamage()
					/ math.max(0.5, enemyTowers[1]:GetSecondsPerAttack() or 1)
					* 5
				- bot:GetHealthRegen() * 5
			local towerShare = bot:GetActualIncomingDamage(towerDamage, DamageType.Physical)
				/ math.max(1, bot:GetHealth())
			if towerShare > 0.4 then
				shouldStepOut = true
				-- Line (at most every 5s per bot): tower-step-out why=damage share= (5s of tower hits over the bot's HP).
				if DotaTime() >= (bot._towerStepOutLogAt or -999) and not Fu.IsMeepoClone(bot) then
					bot._towerStepOutLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s tower-step-out why=damage share=%.2f towerDmg5s=%d hp=%d",
							DotaTime(),
							ShortHeroName(bot),
							towerShare,
							math.floor(towerDamage),
							bot:GetHealth()
						)
					)
				end
			end
		end
		-- #324: step out toward our lane front and away from the other enemy towers (PushRules.StepOutPoint).
		if shouldStepOut then
			local towerLoc = enemyTowers[1]:GetLocation()
			local x, y, why, others = Push.StepOutPick(bot, enemyTowers[1], safeDistance, lane)
			if x ~= nil then
				-- The walk back to the lane front holds for a few seconds after this (Push.FrontWalkHoldThink).
				Push.NoteStepOutFront(bot, lane, enemyTowers[1], x, y)
				local point = Vector(x, y, towerLoc.z)
				if DotaTime() >= (bot._stepOutPickLogAt or -999) and not Fu.IsMeepoClone(bot) then
					bot._stepOutPickLogAt = DotaTime() + 2
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s step-out-pick why=%s lane=%s tower=%s to=%.0f,%.0f others=%d hp=%.2f",
							DotaTime(),
							ShortHeroName(bot),
							why,
							tostring(lane),
							string.gsub(enemyTowers[1]:GetUnitName(), "npc_dota_", ""),
							x,
							y,
							#others,
							hpRatio
						)
					)
				end
				bot:Action_MoveToLocation(point)
				return
			end
		end
		if shouldStepOut then
			local retreatLocation =
				Fu.AdjustLocationWithOffsetTowardsFountain(enemyTowers[1]:GetLocation(), safeDistance)
			LogPushStep(bot, lane, "tower-step-out", enemyTowers[1], retreatLocation)
			bot:Action_MoveToLocation(add(retreatLocation, RandomVector(80)))
			Push.NoteOrder(bot, "tower-step-out")
			return
		end
	end
	do
		local laneBuilding = enemyTowers[1] or getLaneTargetBuilding(lane)
		if
			laneBuilding ~= nil
			and Fu.Utils.IsValidTower(laneBuilding)
			and laneBuilding:HasModifier("modifier_fountain_glyph")
		then
			local maxEnemyRange = 0
			local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600)
			for _, enemyHero in ipairs(nearbyEnemies) do
				if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
					local enemyRange = enemyHero:GetAttackRange()
					if enemyRange > maxEnemyRange then
						maxEnemyRange = enemyRange
					end
				end
			end
			local backOffset = -1000 - maxEnemyRange
			local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, backOffset)
			local enemyCreeps = bot:GetNearbyCreeps(attackRange + 200, true) or {}
			if
				#enemyCreeps > 0
				and Fu.CanBeAttacked(enemyCreeps[1])
				and not enemyCreeps[1]:HasModifier("modifier_fountain_glyph")
			then
				bot:Action_AttackUnit(enemyCreeps[1], true)
			else
				bot:Action_MoveToLocation(add(retreatLocation, RandomVector(200)))
			end
			return
		end
	end
	-- Weaver's Swarm (#602, maintainer 2026-12-27: "prioritize below heroes but on top of creeps"): a beetle on this bot
	-- or an ally in reach, when safe and not outnumbered, after the tower step-out and the Glyph wait above, before the
	-- wave on the bot (Push.GatherAct "front"; game 273 wisp t=1207: gather-act act=creeps with a beetle on her). With an
	-- enemy hero within 1200 it waits for the hero hit below (swarm_beetle.lua; [SHy-ROAM] swarm by=push_*).
	local swarmBy = lane == LANE_TOP and "push_top" or lane == LANE_MID and "push_mid" or "push_bot"
	if
		#(bot:GetNearbyHeroes(1200, true, BotMode.None) or {}) == 0
		and require(GetScriptDirectory() .. "/lib/systems/swarm_beetle").ModeThink(bot, swarmBy)
	then
		return
	end
	do
		local enemyLaneCreeps = bot:GetNearbyLaneCreeps(1200, true)
		local creepOnMe = false
		if enemyLaneCreeps then
			for _, creep in ipairs(enemyLaneCreeps) do
				if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
					creepOnMe = true
					break
				end
			end
		end
		if not creepOnMe then
			creepOnMe = bot:WasRecentlyDamagedByCreep(1.0)
		end
		-- An enemy summon on us or next to the bot (Push.GatherSummon; live game on build 1c4f294 47:28): the gather act
		-- decides on it though no creep hits this bot (it hits an ally next to it). Read from the push's cached creep
		-- list, once per botState (0.2s).
		if not creepOnMe then
			if botState.summonNear == nil then
				botState.summonNear = Push.GatherSummon(bot, botState.nearbyCreeps) ~= nil
			end
			creepOnMe = botState.summonNear
		end
		-- targetLocation can be the hero's own spot once they are ahead of the wave, so moving there
		-- left them standing in the creeps that were already hitting them.
		-- With no enemy hero near, the wave on it is hit (it was a 700 step back, then the walk in again: game 099
		-- 21:18-21:55); under an enemy tower or hurt it still steps out (Push.GatherAct).
		-- A wait keeps its hold out of the creeps' range (Push.GatherWaitHolding, game 100 t=2804-2816).
		-- Game 109: after gather-spot-end the block is set but creep damage may have aged out, so GatherAct never
		-- ran and PushThink walked into the wave (ES t=993). Enter while the block holds too.
		if
			(creepOnMe or Push.GatherWaitHolding(bot) or Push.GatherCreepLatched(bot) or Push.GatherSpotBlocked(bot))
			and Push.GatherAct(bot, "front", nil, Push.WindowT4(lane) or Push.WindowFort())
		then
			return
		end
	end
	-- Allow hitting a tower already in attack range even without a creep wave
	-- (supports like Shadow Shaman often stand on tower with no ally creeps).
	local buildingInHitRange = false
	do
		local earlyBuilding = enemyTowers[1] or getLaneTargetBuilding(lane)
		if
			earlyBuilding ~= nil
			and Fu.IsValidBuilding(earlyBuilding)
			and Fu.CanBeAttacked(earlyBuilding)
			and not Push.HasBackdoorProtect(earlyBuilding)
			and Fu.IsInRange(bot, earlyBuilding, attackRange + 150)
		then
			buildingInHitRange = true
		end
	end
	local hasPushSupport = #allyLaneCreeps >= 1 or #alliesNearBot > #enemiesNearBot or buildingInHitRange
	local enemyFountainPoint = gameState.team == Team.Radiant and direFountainTpPoint or radiantFountainTpPoint
	local distanceToEnemyFountain = getLocationToLocationDistance(botLocation, enemyFountainPoint)
	if distanceToEnemyFountain < 3000 or botState.distanceToAncient < 1500 then
		local wasHitByTower = bot:WasRecentlyDamagedByTower(3)
		local isUnsupported = #allyLaneCreeps < 2 and #alliesNearBot < 3
		if wasHitByTower and isUnsupported then
			local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
			bot:Action_MoveToLocation(add(retreatLocation, RandomVector(100)))
			return
		end
		if distanceToEnemyFountain < 2000 and not bot:WasRecentlyDamagedByAnyHero(1) then
			enemyAncient = gameState.enemyAncient
			if
				enemyAncient
				and Fu.CanBeAttacked(enemyAncient)
				and not Push.HasBackdoorProtect(enemyAncient)
				and botState.distanceToAncient < 1000
			then
				bot:Action_AttackUnit(enemyAncient, true)
				return
			end
			local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
			bot:Action_MoveToLocation(add(retreatLocation, RandomVector(100)))
			return
		end
	end
	enemyAncient = gameState.enemyAncient
	local alliesNearAncient = enemyAncient and Fu.GetAlliesNearLoc(enemyAncient:GetLocation(), 1600)
	if
		enemyAncient
		and botState.distanceToAncient < 1000
		and Fu.CanBeAttacked(enemyAncient)
		and not Push.HasBackdoorProtect(enemyAncient)
		and (
			#Push.GetAllyHeroesAttackingUnit(enemyAncient) >= 3
			or #Push.GetAllyCreepsAttackingUnit(enemyAncient) >= 4
			or enemyAncient:GetHealthRegen() < 20
			or (alliesNearAncient and #alliesNearAncient or 0) >= 4
		)
	then
		bot:Action_AttackUnit(enemyAncient, true)
		return
	end
	if not hasPushSupport then
		local distanceToTarget = GetUnitToLocationDistance(bot, targetLocation)
		if distanceToTarget > 300 then
			LogPushStep(bot, lane, "no-support-move", nil, targetLocation)
			bot:Action_MoveToLocation(targetLocation)
			Push.NoteStep(bot, lane, "no-support-move", "move", nil, targetLocation, 300)
			return
		end
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, -300)
		LogPushStep(bot, lane, "no-support-attack-move", nil, laneFront)
		bot:Action_AttackMove(laneFront)
		Push.NoteStep(bot, lane, "no-support-attack-move", "attack-move", nil, laneFront)
		return
	end
	local specialUnitRange = math.min(700 + attackRange, 1600)
	if enemyAncient and botState.distanceToAncient < 2600 then
		specialUnitRange = 1600
	end
	local specialUnits = botState.nearbyCreeps
	local cacheKey = CacheKeys.PUSH_SPECIAL_CREEPS + bot:GetPlayerID()
	local cachedUnits = Fu.Utils.GetCachedVars(cacheKey, 0.2)
	if cachedUnits then
		specialUnits = cachedUnits
	else
		specialUnits = Push.GetSpecialUnitsNearby(bot, specialUnits, specialUnitRange)
		Fu.Utils.SetCachedVars(cacheKey, specialUnits)
	end
	local teamFountain = locationState.teamFountain
	local hasEnemyTower = Fu.IsValidBuilding(enemyTowers[1])
	local towerDistanceToFountain = hasEnemyTower and GetUnitToLocationDistance(enemyTowers[1], teamFountain) or 0
	-- Priority while pushing: heroes > creeps > towers.
	do
		local nearbyEnemies = bot:GetNearbyHeroes(1200, true, BotMode.None) or {}
		if #nearbyEnemies > 0 and #alliesNearBot >= #nearbyEnemies then
			local weakestEnemy = nil
			local lowestHealth = 999999
			for _, enemyHero in ipairs(nearbyEnemies) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.CanBeAttacked(enemyHero)
					and not Fu.IsSuspiciousIllusion(enemyHero)
					and not HeroCoveredByTower(bot, enemyHero, #alliesNearBot, #nearbyEnemies, lane)
				then
					local health = enemyHero:GetHealth()
					if health < lowestHealth then
						lowestHealth = health
						weakestEnemy = enemyHero
					end
				end
			end
			if weakestEnemy then
				LogPushStep(bot, lane, "hit-hero", weakestEnemy, nil)
				bot:Action_AttackUnit(weakestEnemy, true)
				return
			end
		end
	end
	-- Weaver's Swarm (#602): with an enemy hero within 1200 the hero hit above came first; the beetle still before the
	-- creeps and buildings.
	if require(GetScriptDirectory() .. "/lib/systems/swarm_beetle").ModeThink(bot, swarmBy) then
		return
	end
	-- A creep in attack range first, the lowest-HP one (#400, Push.WaveCreep), with the filters of the loop below.
	do
		local waveCreep = Push.WaveCreep(bot, specialUnits, attackRange, function(unit)
			if Fu.IsTormentor(unit) or Fu.IsRoshan(unit) then
				return false
			end
			if unit:GetTeam() == TEAM_NEUTRAL and unit:GetAttackTarget() ~= bot then
				return false
			end
			return not hasEnemyTower or GetUnitToLocationDistance(unit, teamFountain) < towerDistanceToFountain + 500
		end)
		if waveCreep ~= nil then
			bot:Action_AttackUnit(waveCreep, true)
			return
		end
	end
	-- Attack the first special unit that qualifies; skip the rest (was a repeat/break "continue").
	for _, unit in ipairs(specialUnits) do
		if not Fu.IsValid(unit) or not Fu.CanBeAttacked(unit) then
			goto continue
		end
		if Fu.IsTormentor(unit) or Fu.IsRoshan(unit) then
			goto continue
		end
		-- Game 032, 13:25: Techies, Pudge and OD, pushing mid, paced by a neutral camp next to
		-- the Dire outpost (moved 98-215 in 10s): the nearby-creep list includes neutrals, so
		-- they hit the camp, then walked back toward the lane. Pushing leaves neutrals alone
		-- unless one is hitting this hero.
		if unit:GetTeam() == TEAM_NEUTRAL and unit:GetAttackTarget() ~= bot then
			goto continue
		end
		-- Held out of a tower (a step-out, or a tower hold): no walk under it for a creep (Push.StepOutCreepSkip).
		if Push.StepOutCreepSkip(bot, lane, unit) then
			goto continue
		end
		if hasEnemyTower and GetUnitToLocationDistance(unit, teamFountain) >= towerDistanceToFountain + 500 then
			goto continue
		end
		LogPushStep(bot, lane, "hit-unit", unit, nil)
		bot:Action_AttackUnit(unit, true)
		Push.NoteStep(bot, lane, "hit-unit", "attack", unit, nil)
		do
			return
		end
		::continue::
	end
	local pushTarget = pickPushTarget(bot, lane, targetLocation)
	-- A T4 out of reach in a T4 window: approached from this lane's T3 spot (Push.T4ApproachLocation, live game 56070de
	-- fix), not from the direction of our fountain (up the mid lane, past a live mid T3).
	if
		pushTarget ~= nil
		and Fu.IsValidBuilding(pushTarget)
		and PushRules.IsT4Name(pushTarget:GetUnitName())
		and Push.WindowT4(lane) ~= nil
		and not Fu.IsInRange(bot, pushTarget, attackRange + 150)
	then
		local t4Approach = Push.T4ApproachLocation(lane, pushTarget, attackRange)
		if t4Approach ~= nil then
			bot:Action_MoveToLocation(add(t4Approach, RandomVector(50)))
			Push.NoteStep(bot, lane, "approach-target", "move", pushTarget, t4Approach)
			return
		end
	end
	if
		pushTarget
		and Fu.IsValidBuilding(pushTarget)
		and Fu.CanBeAttacked(pushTarget)
		and not Push.HasBackdoorProtect(pushTarget)
	then
		if Fu.IsInRange(bot, pushTarget, attackRange + 150) then
			LogPushStep(bot, lane, "hit-target", pushTarget, nil)
			bot:Action_AttackUnit(pushTarget, true)
			Push.NoteStep(bot, lane, "hit-target", "attack", pushTarget, nil)
		else
			if Push.TowerNoCreepHoldThink(bot, lane, pushTarget) then
				return
			end
			local approachLocation = Fu.AdjustLocationWithOffsetTowardsFountain(pushTarget:GetLocation(), attackRange)
			LogPushStep(bot, lane, "approach-target", pushTarget, approachLocation)
			bot:Action_MoveToLocation(add(approachLocation, RandomVector(50)))
			Push.NoteStep(bot, lane, "approach-target", "move", pushTarget, approachLocation)
		end
		return
	end
	local laneTarget = getLaneTargetBuilding(lane)
	if
		laneTarget ~= nil
		and Fu.IsValidBuilding(laneTarget)
		and Fu.CanBeAttacked(laneTarget)
		and not Push.HasBackdoorProtect(laneTarget)
	then
		local distance = GetUnitToUnitDistance(bot, laneTarget)
		if distance <= attackRange + 150 then
			LogPushStep(bot, lane, "hit-lane-building", laneTarget, nil)
			bot:Action_AttackUnit(laneTarget, true)
			Push.NoteStep(bot, lane, "hit-lane-building", "attack", laneTarget, nil)
			return
		else
			local approachLocation = Fu.AdjustLocationWithOffsetTowardsFountain(laneTarget:GetLocation(), attackRange)
			LogPushStep(bot, lane, "approach-lane-building", laneTarget, approachLocation)
			bot:Action_MoveToLocation(approachLocation)
			Push.NoteStep(bot, lane, "approach-lane-building", "move", laneTarget, approachLocation)
			return
		end
	end
	-- The tower ahead is backdoor-protected (no creeps of ours at it): wait for the wave outside its attack
	-- range. The fallback below attack-moves to the lane front, which is right under that tower: game 038,
	-- 27:50, Dire's five idled under Radiant's bottom T2 (push capped to 0.25 by the backdoor) taking hits.
	for _, tower in ipairs(bot:GetNearbyTowers(1200, true) or {}) do
		if Fu.IsValidBuilding(tower) and Push.HasBackdoorProtect(tower) then
			-- GetAttackRange on a building is not in docs/BOT_API_RUNTIME.md: guarded, with 700 as an unverified
			-- fallback; the log prints the range used so a game confirms it.
			local okRange, rawRange = pcall(function()
				return tower:GetAttackRange()
			end)
			local baseRange = (okRange and type(rawRange) == "number" and rawRange > 0) and rawRange or 700
			local towerRange = baseRange + tower:GetBoundingRadius() + bot:GetBoundingRadius()
			local towerDistance = GetUnitToUnitDistance(bot, tower)
			if towerDistance < towerRange + 150 then
				if DotaTime() >= (bot._pushWaitOutsideLogAt or -999) then
					bot._pushWaitOutsideLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s wait-outside-tower why=backdoor tower=%s dist=%d range=%d",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							tower:GetUnitName(),
							towerDistance,
							towerRange
						)
					)
				end
				local waitLocation = Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), towerRange + 250)
				bot:Action_MoveToLocation(add(waitLocation, RandomVector(80)))
				Push.NoteStep(bot, lane, "wait-outside", "move", nil, waitLocation, 150)
				return
			end
		end
	end
	if distanceToEnemyFountain > 2500 then
		local nearbyEnemies = bot:GetNearbyHeroes(attackRange + 300, true, BotMode.None) or {}
		for _, enemyHero in ipairs(nearbyEnemies) do
			if Fu.IsValidHero(enemyHero) and Fu.CanBeAttacked(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				bot:Action_AttackUnit(enemyHero, true)
				return
			end
		end
	end
	if distanceToEnemyFountain < 2500 and #allyLaneCreeps < 2 then
		local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
		LogPushStep(bot, lane, "fallback-back", nil, retreatLocation)
		bot:Action_MoveToLocation(add(retreatLocation, RandomVector(100)))
		Push.NoteStep(bot, lane, "fallback-back", "move", nil, retreatLocation, 150)
	else
		local distanceToTarget = GetUnitToLocationDistance(bot, targetLocation)
		if distanceToTarget > 300 then
			LogPushStep(bot, lane, "fallback-move", nil, targetLocation)
			bot:Action_MoveToLocation(targetLocation)
			Push.NoteStep(bot, lane, "fallback-move", "move", nil, targetLocation, 300)
		else
			local laneFront = GetLaneFrontLocation(gameState.team, lane, 200)
			LogPushStep(bot, lane, "fallback-attack-move", nil, laneFront)
			bot:Action_AttackMove(laneFront)
			Push.NoteStep(bot, lane, "fallback-attack-move", "attack-move", nil, laneFront)
		end
	end
end
-- The push step hold (#12, items 86 and 93; game 101 t=1109-1120 and 1503-1514: at the Dire T4 with no enemy hero
-- near, PushThink's steps alternated (to-front, approach-target, hit-unit, fallback-attack-move) and 15-20 SHy-STUCK
-- push lines read enemies=0). Push.NoteStep records the step PushThink just ordered; on the next thinks
-- Push.StepHoldThink orders it again instead of working the steps out anew, until PushRules.StepHold lets go: after
-- STEP_HOLD_SECONDS, an enemy hero within 1200, a hit from a hero or tower, an HP drop, the push target or the step's
-- unit gone, a move that arrived, or creeps hitting a bot that is not attacking. bot._stepHold: lane, kind, order (move,
-- attack, attack-move), unit, location, reach (a move without a unit ends within it), start, lastAt, hp, target, holds.
-- Line: [SHy-PUSH] push-step-hold step= was= after= (a step change less than 4s after the last one within 1600 of an
-- enemy tower, once per 4s per bot) with how the last hold ended (prevEnd=, prevHolds= thinks it re-ordered).
-- A bot whose heal trip was held in a window (Push.HealTripHeldFloor, 20-30% HP) stays out of every enemy tower's
-- reach + HELD_TOWER_MARGIN: inside it, it walks out (back toward our fountain); within HELD_TOWER_BAND past that, it
-- hits a creep in its attack range that stands outside the tower's reach, or holds where it is, so the push's approach
-- steps don't walk it back under the tower (game 102 t=1805: Death Prophet at 29%). Returns true when it gave an order.
-- Line (once per 5s per bot): [SHy-PUSH] held-step-out tower= dist= reach= act=out|creep|hold hp=.
Push.HELD_TOWER_MARGIN = 150
Push.HELD_TOWER_BAND = 300
-- A bot whose low-HP retreat TP is held in a window (Usage.RetreatTpHeld, PushRules.RetreatTpHold; #12 game 105 fix
-- A.4) does not rejoin the hit at that HP: inside an enemy tower's reach + HELD_TOWER_MARGIN it walks out (toward our
-- fountain); else it walks to RETREAT_HOLD_OFFSET from the window's target toward our fountain (the group's side) when it
-- is more than RETREAT_HOLD_NEAR from there and that spot is outside every nearby tower's reach + margin, or stands. No
-- attack order. Returns true while the hold runs (it always gives an order).
-- Line (once per 5s per bot): [SHy-PUSH] retreat-tp-held act=out|group|hold tower= dist= reach= spotDist= hp=.
Push.RETREAT_HOLD_OFFSET = 1200
Push.RETREAT_HOLD_NEAR = 400
function Push.RetreatTpHeldThink(bot, lane)
	local now = DotaTime()
	if now >= (bot._retreatTpHeldUntil or -999) then
		return false
	end
	-- The TP rule that sets the hold runs only in retreat mode, so the push renews it here while the rule still holds
	-- (else the bot flipped between push and retreat every 3s); an enemy hero within 1600, HP under
	-- RETREAT_TP_HOLD_HP, HP back to 0.34 or the window's end lets go at once.
	local why, _, dead, baseTarget = Push.AdvantageWindow(GetTeam())
	local hp = Fu.GetHP(bot)
	local enemiesNear = 0
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemiesNear = enemiesNear + 1
		end
	end
	if
		hp >= 0.34
		or not PushRules.RetreatTpHold({
			why = why,
			dead = dead,
			baseTarget = baseTarget,
			enemiesNear = enemiesNear,
			hp = hp,
		})
	then
		bot._retreatTpHeldUntil = nil
		return false
	end
	bot._retreatTpHeldUntil = now + 3
	local towers = {}
	local tower, reach, distance = nil, 0, math.huge
	for _, nearbyTower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
		if IsStandingTower(nearbyTower) then
			local towerReach = TowerReach(bot, nearbyTower)
			towers[#towers + 1] = { unit = nearbyTower, reach = towerReach }
			local towerDistance = GetUnitToUnitDistance(bot, nearbyTower)
			if towerDistance - towerReach < distance - reach then
				tower, reach, distance = nearbyTower, towerReach, towerDistance
			end
		end
	end
	local act, spotDist = "hold", -1
	if tower ~= nil and distance < reach + Push.HELD_TOWER_MARGIN then
		act = "out"
		bot:Action_MoveToLocation(
			Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), reach + Push.HELD_TOWER_MARGIN + 100)
		)
	else
		local _, _, _, _, groupLoc = Push.AdvantageWindow(GetTeam())
		local spot = groupLoc ~= nil and Fu.AdjustLocationWithOffsetTowardsFountain(groupLoc, Push.RETREAT_HOLD_OFFSET)
			or nil
		if spot ~= nil then
			spotDist = GetUnitToLocationDistance(bot, spot)
			for _, t in ipairs(towers) do
				if GetUnitToLocationDistance(t.unit, spot) < t.reach + Push.HELD_TOWER_MARGIN then
					spot = nil
					break
				end
			end
		end
		if spot ~= nil and spotDist > Push.RETREAT_HOLD_NEAR then
			act = "group"
			bot:Action_MoveToLocation(spot)
		else
			bot:Action_MoveToLocation(bot:GetLocation())
		end
	end
	if now >= (bot._retreatTpHeldLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._retreatTpHeldLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s retreat-tp-held act=%s tower=%s dist=%d reach=%d spotDist=%d hp=%.2f lane=%s",
				now,
				ShortHeroName(bot),
				act,
				tower ~= nil and (string.gsub(tower:GetUnitName(), "npc_dota_", "")) or "-",
				tower ~= nil and math.floor(distance) or -1,
				math.floor(reach),
				math.floor(spotDist),
				Fu.GetHP(bot),
				tostring(lane)
			)
		)
	end
	return true
end
function Push.HealTripHeldThink(bot, lane)
	if DotaTime() >= (bot._healTripHeldUntil or -999) then
		return false
	end
	local tower, reach, distance = nil, 0, math.huge
	for _, nearbyTower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
		if IsStandingTower(nearbyTower) then
			local towerReach = TowerReach(bot, nearbyTower)
			local towerDistance = GetUnitToUnitDistance(bot, nearbyTower)
			if towerDistance - towerReach < distance - reach then
				tower, reach, distance = nearbyTower, towerReach, towerDistance
			end
		end
	end
	if tower == nil or distance > reach + Push.HELD_TOWER_MARGIN + Push.HELD_TOWER_BAND then
		return false
	end
	local act = "hold"
	if distance < reach + Push.HELD_TOWER_MARGIN then
		act = "out"
		local outLocation =
			Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), reach + Push.HELD_TOWER_MARGIN + 100)
		bot:Action_MoveToLocation(outLocation)
		Push.NoteStep(bot, lane, "held-step-out", "move", nil, outLocation, 100)
	else
		local creepTarget = nil
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(bot:GetAttackRange() + 100, 1600), true) or {}) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and GetUnitToUnitDistance(creep, tower) > reach + 50 then
				creepTarget = creep
				break
			end
		end
		if creepTarget ~= nil then
			act = "creep"
			bot:Action_AttackUnit(creepTarget, true)
		else
			bot:Action_MoveToLocation(bot:GetLocation())
		end
	end
	if DotaTime() >= (bot._heldStepOutLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._heldStepOutLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s held-step-out tower=%s dist=%d reach=%d act=%s hp=%.2f",
				DotaTime(),
				ShortHeroName(bot),
				(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				math.floor(distance),
				math.floor(reach),
				act,
				Fu.GetHP(bot)
			)
		)
	end
	return true
end
-- The enemy towers around a step-out (#324, game 110): every standing enemy tower within STEP_OUT_OTHERS_RANGE of it,
-- from the building list (GetNearbyTowers reads around the bot only, and a step-out point further out could land in a
-- tower it never listed). reach: the attack range (read under pcall, 700 as at the backdoor wait); StepOutPoint adds 200.
Push.STEP_OUT_OTHERS_RANGE = 3500
function Push.StepOutOthers(tower)
	local towerLoc = tower:GetLocation()
	local others = {}
	for _, other in pairs(GetUnitList(UnitType.EnemyBuildings) or {}) do
		if other ~= tower and Push.IsBuildingStanding(other) and other:IsTower() then
			local otherLoc = other:GetLocation()
			local dx, dy = otherLoc.x - towerLoc.x, otherLoc.y - towerLoc.y
			if dx * dx + dy * dy <= Push.STEP_OUT_OTHERS_RANGE * Push.STEP_OUT_OTHERS_RANGE then
				local okRange, range = pcall(function()
					return other:GetAttackRange()
				end)
				others[#others + 1] = {
					x = otherLoc.x,
					y = otherLoc.y,
					reach = (okRange and type(range) == "number" and range > 0) and range or 700,
				}
			end
		end
	end
	return others
end
-- Where this bot steps out of the tower (PushRules.StepOutPoint toward our lane front, clear of the other towers).
-- safe: nil for the tower's attack range + 200, as PushThink's step-out. Returns x, y, why, others (nil x: no point).
function Push.StepOutPick(bot, tower, safe, lane)
	if safe == nil then
		local okRange, range = pcall(function()
			return tower:GetAttackRange()
		end)
		safe = ((okRange and type(range) == "number" and range > 0) and range or 700) + 200
	end
	-- At least the tower's reach + 200 (live game df7ed7d 13:55: step-outs ended 903-909 from a tower of reach 868).
	safe = PushRules.StepOutSafe(safe, TowerReach(bot, tower))
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local others = Push.StepOutOthers(tower)
	local ourFront = GetLaneFrontLocation(GetTeam(), lane, 0)
	local fountainLoc = Fu.GetTeamFountain()
	local x, y, why = PushRules.StepOutPoint(
		{ x = towerLoc.x, y = towerLoc.y },
		safe,
		{ x = botLoc.x, y = botLoc.y },
		ourFront ~= nil and { x = ourFront.x, y = ourFront.y } or nil,
		fountainLoc ~= nil and { x = fountainLoc.x, y = fountainLoc.y } or nil,
		others,
		function(px, py)
			return IsLocationPassable(Vector(px, py, towerLoc.z))
		end
	)
	return x, y, why, others
end
-- A push with no lane creep at the tower holds out of its reach unless the tower falls fast (PushRules.TowerNoCreepHold;
-- live game df7ed7d 13:55: four heroes walked in and out of the Dire mid T1 with no creeps, 13 approaches, 8 step-outs).
-- Called where the push would approach a tower (not in attack range yet). Returns true when it gave an order: by the
-- out / hold band (Push.TowerHoldBand, game 242 fix) a bot walks out to the reach + TowerHoldRules.BAND_TO
-- (Push.StepOutPick), else it stands. Resumes when allied creeps are
-- within TOWER_NO_CREEP_CREEP_RANGE of the tower or our lane front is within TOWER_NO_CREEP_FRONT_RANGE of it.
-- Line (once per 3s per bot, and on a change of act): [SHy-PUSH] tower-no-creep-hold tower= towerHp= groupDps=
-- fallSecs= front= act=out|hold|leave-hg ramp= to=|switch-lane lane= tower= pick=own/team|wait-creeps dist= reach=
-- |base-hit|base-hold why=t4-finish|t4-near|base-window|fort-open target= (Push.NoCreepBaseBlock)
-- |finish-here holdFall= arrive= glyph= real5s= checkFall= taken= share= |finish-end why=no-real-damage holdFall=
-- inReach= real5s= (Push.NoCreepStayHere) past=<dist - reach>
-- turn=band|in-reach|dwell (on a change of the band's act, else -) actAge=<seconds the previous act lasted, -: no
-- change>; act=go why=window window= windowDps=
-- heroes= fallSecs= when a window lets the group in (PR #327, live game 5037a70 63:19). On the enemy high ground (a T3
-- or T4) a bot out of reach no longer stands: Push.NoCreepLeaveHighGround. Elsewhere the hold runs only near the
-- tower (Push.NoCreepHoldTooFar, game 244 fix): farther, act=far dist= reach= past= farBy= and the push's walk runs; a
-- standing hold prints farBy= (dist - reach - TowerHoldRules.NEAR, 0 or less).
function Push.TowerNoCreepHoldThink(bot, lane, tower)
	if not Push.IsBuildingStanding(tower) or not tower:IsTower() or Fu.IsMeepoClone(bot) then
		return false
	end
	local towerLoc = tower:GetLocation()
	local creepsNear = 0
	-- creepsComing: one of ours within NO_CREEP_SWITCH_CREEP_RANGE, on its way (the high-ground leave waits for it).
	local creepsComing = false
	for _, creep in ipairs(GetUnitList(UnitType.AlliedCreeps) or {}) do
		if creep ~= nil and not creep:IsNull() and creep:IsAlive() and creep:IsCreep() then
			local creepDist = GetUnitToLocationDistance(creep, towerLoc)
			if creepDist <= PushRules.TOWER_NO_CREEP_CREEP_RANGE then
				creepsNear = creepsNear + 1
				break
			end
			if creepDist <= PushRules.NO_CREEP_SWITCH_CREEP_RANGE then
				creepsComing = true
			end
		end
	end
	if creepsNear > 0 then
		return false
	end
	-- An enemy hero in the fight is the fight logic's, not this hold's.
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			return false
		end
	end
	-- The team's fresh lane switch target: no hold for creeps there, the push walks in and hits it (#614 decision).
	if Push.LaneSwitchGo(bot, lane, tower) then
		return false
	end
	-- #615's live open-lane switch names this tower: the push walks in and hits it (Push.OpenLaneTargetIs).
	if Push.OpenLaneTargetIs(bot, lane, tower) then
		return false
	end
	local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
	local frontToTower = laneFront ~= nil and GetUnitToLocationDistance(tower, laneFront) or math.huge
	local groupDps = (Push.TowerLastHitDamage(tower, 0, PushRules.TOWER_NO_CREEP_FALL_SECONDS) or 0)
		/ PushRules.TOWER_NO_CREEP_FALL_SECONDS
	local okDps, towerDps = pcall(function()
		return bot:GetActualIncomingDamage(tower:GetAttackDamage(), DamageType.Physical)
			/ math.max(0.5, tower:GetSecondsPerAttack() or 1)
	end)
	local now = DotaTime()
	local own = bot._stepOutFrontHold
	-- A window on this lane: the heroes' damage wherever they stand (Push.NoCreepWindowDps), the backdoor applied.
	local windowOnLane, windowLeft = Push.AdvantageWindowOnLane(lane)
	local windowDps, windowHeroes, windowWalk = 0, 0, nil
	if windowOnLane and windowLeft ~= nil then
		windowDps, windowHeroes, windowWalk = Push.NoCreepWindowDps(tower)
	end
	local towerName = tower:GetUnitName()
	-- This bot's own hits on the tower (PushRules.TowerNoCreepOwnHits, live game 213 22:47): the per-hit damage as
	-- Push.TowerLastHitDamage reads it (the tower's GetActualIncomingDamage, else the Dota armor formula).
	local ownHit, ownWindup, ownSpa, ownInside = 0, 0.3, 1.7, 0
	pcall(function()
		local raw = bot:GetAttackDamage() or 0
		local perHit = tower:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
		if type(perHit) ~= "number" or perHit <= 0 then
			local armor = tower:GetArmor() or 0
			perHit = raw * (1 - 0.06 * armor / (1 + 0.06 * math.abs(armor)))
		end
		local attackRange = bot:GetAttackRange() or 150
		local attackReach = attackRange + bot:GetBoundingRadius() + tower:GetBoundingRadius()
		local windup = (bot:GetAttackPoint() or 0.3) / math.max(0.1, bot:GetAttackSpeed() or 1)
		local projectile = bot:GetAttackProjectileSpeed() or 0
		if attackRange > 300 and projectile > 0 then
			windup = windup + attackReach / projectile
		end
		ownInside = math.max(0, TowerReach(bot, tower) - attackReach)
			/ math.max(100, bot:GetCurrentMovementSpeed() or 0)
		ownWindup, ownSpa, ownHit = windup, bot:GetSecondsPerAttack() or 1.7, perHit
	end)
	local verdict, fallSecs, goWhy, ownHits = PushRules.TowerNoCreepHold({
		creepsNear = creepsNear,
		frontToTower = frontToTower,
		towerHp = tower:GetHealth(),
		groupDps = groupDps,
		towerDps = okDps and towerDps or 0,
		health = bot:GetHealth(),
		stepOutSince = (own ~= nil and own.tower == tower) and now - own.at or nil,
		windowLeft = windowOnLane and windowLeft or nil,
		windowDps = windowDps,
		heroes = windowHeroes,
		walk = windowWalk,
		backdoor = string.find(towerName, "tower1", 1, true) == nil,
		ownHitDamage = ownHit,
		ownInsideWalk = ownInside,
		ownWindup = ownWindup,
		ownSpa = ownSpa,
	})
	-- This bot's own hits let it in (game 213 fix). Once per 3s per bot.
	if goWhy == "own-hits" and now >= (bot._noCreepOwnLogAt or -999) then
		bot._noCreepOwnLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s finish-over=tower-no-creep-hold tower=%s towerHp=%d hits=%s secs=%s hitDmg=%d groupDps=%d dist=%d backdoor=%d",
				now,
				ShortHeroName(bot),
				(string.gsub(towerName, "npc_dota_", "")),
				tower:GetHealth(),
				tostring(ownHits or "-"),
				fallSecs ~= nil and string.format("%.1f", fallSecs) or "-",
				math.floor(ownHit),
				math.floor(groupDps),
				math.floor(GetUnitToUnitDistance(bot, tower)),
				string.find(towerName, "tower1", 1, true) == nil and 1 or 0
			)
		)
	end
	if verdict ~= "hold" then
		-- The window let the group in (PushRules.TowerNoCreepWindowGo). Once per 3s per bot.
		if goWhy == "window" and now >= (bot._noCreepHoldLogAt or -999) then
			bot._noCreepHoldLogAt = now + 3
			bot._noCreepHoldLogAct = "go"
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s tower-no-creep-hold tower=%s towerHp=%d act=go why=window window=%.0f windowDps=%d heroes=%d fallSecs=%s",
					now,
					ShortHeroName(bot),
					(string.gsub(towerName, "npc_dota_", "")),
					tower:GetHealth(),
					windowLeft or 0,
					math.floor(windowDps),
					windowHeroes,
					fallSecs ~= nil and string.format("%.1f", fallSecs) or "-"
				)
			)
		end
		return false
	end
	local reach = TowerReach(bot, tower)
	local act = "hold"
	local extra = ""
	-- Out or hold by the band shared with the hold after a step-out (Push.TowerHoldBand, game 242 fix: one line at the
	-- reach + 150 flickered out/hold every think).
	local towerDist = GetUnitToUnitDistance(bot, tower)
	-- Only near the tower (game 244 fix): farther, the push's own walk to the tower runs. The high-ground leave picks its
	-- own spot (Push.NoCreepLeaveHighGround), so it has no such limit.
	local leaveHighGround = PushRules.IsHighGroundTowerName(towerName) and goWhy ~= "step-out-window"
	local farBy = nil
	if not leaveHighGround then
		local tooFar
		tooFar, farBy = Push.NoCreepHoldTooFar(bot, tower, reach, towerDist)
		if tooFar then
			if now >= (bot._noCreepHoldLogAt or -999) or bot._noCreepHoldLogAct ~= "far" then
				bot._noCreepHoldLogAt = now + 3
				bot._noCreepHoldLogAct = "far"
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s tower-no-creep-hold tower=%s towerHp=%d act=far dist=%d reach=%d past=%d farBy=%d",
						now,
						ShortHeroName(bot),
						(string.gsub(towerName, "npc_dota_", "")),
						tower:GetHealth(),
						math.floor(towerDist),
						math.floor(reach),
						math.floor(towerDist - reach),
						math.floor(farBy)
					)
				)
			end
			return false
		end
	end
	-- The stay at a tower the group is finishing comes before the out / hold band (headless game 304 t=2338-2345: a
	-- finish-here bot walked into reach and the band walked it out again, `act=out turn=in-reach`; the mid T3 stayed at
	-- 1896 HP and fell 225 s later). Push.NoCreepStayHere ran only inside the high-ground leave, after the band.
	local stayAct, stayExtra = nil, nil
	if leaveHighGround then
		stayAct, stayExtra = Push.NoCreepStayHere(bot, tower, fallSecs)
	end
	local bandAct, turn, changedAge = nil, nil, nil
	if stayAct == nil then
		bandAct, turn, changedAge = Push.TowerHoldBand(bot, tower, reach, towerDist)
	end
	if stayAct ~= nil then
		act, extra = stayAct, stayExtra
	elseif bandAct == "out" then
		act = "out"
		local outTo = reach + Push.TowerHoldRules.BAND_TO
		local x, y = Push.StepOutPick(bot, tower, outTo, lane)
		if x ~= nil then
			bot:Action_MoveToLocation(Vector(x, y, towerLoc.z))
		else
			bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(towerLoc, outTo))
		end
	elseif leaveHighGround then
		-- No creep of ours on the enemy high ground: no waiting there (maintainer, live game 5037a70 63:19). A
		-- neighbouring lane's open T3 (its T2 down, #614), else down the nearest ramp (Push.NoCreepLeaveHighGround).
		-- Not after a step-out the window would take the tower for: that bot stands out of reach as before.
		act, extra = Push.NoCreepLeaveHighGround(bot, lane, tower, creepsComing)
	else
		bot:Action_MoveToLocation(bot:GetLocation())
		extra = string.format(" farBy=%d", math.floor(farBy or 0))
	end
	-- A change of act prints at once (the leave and the switch start), else once per 3s.
	if now >= (bot._noCreepHoldLogAt or -999) or act ~= bot._noCreepHoldLogAct then
		bot._noCreepHoldLogAt = now + 3
		bot._noCreepHoldLogAct = act
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s tower-no-creep-hold tower=%s towerHp=%d groupDps=%d fallSecs=%s front=%d act=%s%s dist=%d reach=%d past=%d turn=%s actAge=%s",
				now,
				ShortHeroName(bot),
				(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				tower:GetHealth(),
				groupDps,
				fallSecs ~= nil and string.format("%.1f", fallSecs) or "-",
				frontToTower == math.huge and -1 or math.floor(frontToTower),
				act,
				extra,
				math.floor(towerDist),
				math.floor(reach),
				math.floor(towerDist - reach),
				changedAge ~= nil and turn or "-",
				changedAge ~= nil and string.format("%.1f", changedAge) or "-"
			)
		)
	end
	return true
end
-- The heroes' attack damage per second on a tower, read wherever they stand (PushRules.TowerNoCreepWindowGo): each
-- alive member of the team within NO_CREEP_WINDOW_RADIUS of it, one attack after the tower's armor (the engine's
-- GetActualIncomingDamage, else the Dota armor formula as Push.TowerLastHitDamage) over its seconds per attack
-- (TempoRules.HeroBuildingDmg5s). Once per NO_CREEP_WINDOW_GAP seconds per team and tower. Returns dps, heroes and
-- walk (their mean seconds to walk into attack range, nil: none). The radius reaches a T4 from a high-ground leave
-- point (1300 below a T3 spot, the T4 about 2000 further in). near (a unit, nil: the tower): count the members within the
-- radius of it instead, not cached (the lane switch's tower damage check: the group at the held tower, #614).
Push.NO_CREEP_WINDOW_RADIUS = 4500
Push.NO_CREEP_WINDOW_GAP = 0.5
Push.noCreepWindowDpsCache = {}
function Push.NoCreepWindowDps(tower, near)
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.noCreepWindowDpsCache[team]
	if near == nil and cache ~= nil and cache.tower == tower and now - cache.at < Push.NO_CREEP_WINDOW_GAP then
		return cache.dps, cache.heroes, cache.walk
	end
	local hits = {}
	local walkSum = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member:IsAlive()
			and not member:IsIllusion()
			and GetUnitToUnitDistance(member, near or tower) <= Push.NO_CREEP_WINDOW_RADIUS
		then
			local ok, perHit = pcall(function()
				local raw = member:GetAttackDamage() or 0
				local reduced = tower:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
				if type(reduced) ~= "number" or reduced <= 0 then
					local armor = tower:GetArmor() or 0
					reduced = raw * (1 - 0.06 * armor / (1 + 0.06 * math.abs(armor)))
				end
				return reduced
			end)
			if ok and type(perHit) == "number" and perHit > 0 then
				hits[#hits + 1] = { damage = perHit, secondsPerAttack = member:GetSecondsPerAttack() or 1 }
				local okWalk, walk = pcall(function()
					local reach = member:GetAttackRange() + member:GetBoundingRadius() + tower:GetBoundingRadius()
					return math.max(0, GetUnitToUnitDistance(member, tower) - reach)
						/ math.max(100, member:GetCurrentMovementSpeed() or 0)
				end)
				walkSum = walkSum + ((okWalk and type(walk) == "number") and walk or 0)
			end
		end
	end
	local dps = TempoRules.HeroBuildingDmg5s(hits) / 5
	local walk = #hits > 0 and walkSum / #hits or nil
	if near == nil then
		Push.noCreepWindowDpsCache[team] = { at = now, tower = tower, dps = dps, heroes = #hits, walk = walk }
	end
	return dps, #hits, walk
end
-- The other lanes for a high-ground no-creep hold (LaneSwitchRules.Pick): per lane 1..3 { t2Down, t3Standing, seen,
-- protected, creeps (ours within NO_CREEP_SWITCH_CREEP_RANGE of its T3; log only since #614), dist (from `from`,
-- straight line), t3 }. protected: Push.HasBackdoorProtect (the three backdoor modifiers or the Glyph) read only on a
-- seen T3 (HasModifier on an unseen unit reads false, global_overrides.lua, so an unseen T3 counts as not open). Once per
-- NO_CREEP_SWITCH_GAP seconds per team (the distances from the first caller's held tower).
Push.NO_CREEP_SWITCH_GAP = 1
Push.noCreepSwitchCache = {}
function Push.NoCreepSwitchLanes(from)
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.noCreepSwitchCache[team]
	if cache ~= nil and now - cache.at < Push.NO_CREEP_SWITCH_GAP then
		return cache.lanes
	end
	local enemy = GetOpposingTeam()
	local lanes = {}
	local range = PushRules.NO_CREEP_SWITCH_CREEP_RANGE
	local creeps = GetUnitList(UnitType.AlliedCreeps) or {}
	for lane, ids in ipairs({
		{ Tower.Top2, Tower.Top3 },
		{ Tower.Mid2, Tower.Mid3 },
		{ Tower.Bot2, Tower.Bot3 },
	}) do
		local t3 = GetTower(enemy, ids[2])
		local info = { t2Down = not Push.IsBuildingStanding(GetTower(enemy, ids[1])), t3Standing = false, creeps = 0 }
		if Push.IsBuildingStanding(t3) then
			info.t3Standing, info.t3 = true, t3
			info.seen = t3:CanBeSeen() == true
			info.protected = info.seen and Push.HasBackdoorProtect(t3) or false
			-- Each modifier of the read, for the line (bp, inBase, active, glyph): whether the two that are not "_active"
			-- stay on a base building all the time is unverified, and this shows it.
			if info.seen then
				local mods = {}
				for _, pair in ipairs({
					{ "modifier_backdoor_protection", "bp" },
					{ "modifier_backdoor_protection_in_base", "inBase" },
					{ "modifier_backdoor_protection_active", "active" },
					{ "modifier_fountain_glyph", "glyph" },
				}) do
					if t3:HasModifier(pair[1]) then
						mods[#mods + 1] = pair[2]
					end
				end
				info.mods = #mods > 0 and table.concat(mods, "+") or "-"
			end
			local t3Loc = t3:GetLocation()
			info.dist = from ~= nil and getLocationToLocationDistance(from, t3Loc) or 0
			do
				for _, creep in ipairs(creeps) do
					if
						creep ~= nil
						and not creep:IsNull()
						and creep:IsAlive()
						and creep:IsCreep()
						and GetUnitToLocationDistance(creep, t3Loc) <= range
					then
						info.creeps = 1
						break
					end
				end
			end
		end
		lanes[lane] = info
	end
	Push.noCreepSwitchCache[team] = { at = now, lanes = lanes }
	return lanes
end
-- No lane to switch to from the high-ground no-creep hold (#614 decision: back off instead). Once per 5s per bot, or
-- when why changes. Line: [SHy-PUSH] lane-switch-refused from= why=protected|unseen|t2-up|just-left|not-neighbour|no-t3
-- why=tower-damage (the picked lane's T3 fails the tower damage check: to= tower= towerHp= groupDps= heroes= fallSecs=
-- towerDps= taken= hp= share= come after lanes=)
-- lanes=<lane>:<why>:seen<0|1>:on<0|1|->:mods=<bp+inBase+active+glyph|-|?>:creeps<n>,... (the other two lanes; on= the
-- backdoor read of a seen T3, mods= its modifiers, ? unseen). No line for why=no-t3 (no other T3 stands: nothing to
-- refuse, e.g. at a T4).
function Push.LogLaneSwitchRefused(bot, lane, lanes, why, avoid, damage)
	local now = DotaTime()
	if Fu.IsMeepoClone(bot) or why == "no-t3" then
		return
	end
	if now < (bot._laneSwitchRefusedLogAt or -999) and bot._laneSwitchRefusedWhy == why then
		return
	end
	bot._laneSwitchRefusedLogAt, bot._laneSwitchRefusedWhy = now + 5, why
	local parts = {}
	for other = 1, 3 do
		if other ~= lane then
			local info = lanes ~= nil and lanes[other] or nil
			local otherOk, otherWhy = Push.LaneSwitchRules.Candidate(lane, other, info)
			if otherOk and other == avoid then
				otherWhy = "just-left"
			end
			parts[#parts + 1] = string.format(
				"%d:%s:seen%d:on%s:mods=%s:creeps%d",
				other,
				otherWhy,
				(info ~= nil and info.seen) and 1 or 0,
				(info ~= nil and info.seen) and (info.protected and "1" or "0") or "-",
				(info ~= nil and info.mods) or "?",
				info ~= nil and info.creeps or 0
			)
		end
	end
	-- why=tower-damage: the numbers of the check (Push.LaneSwitchTowerDamage).
	local numbers = ""
	if why == "tower-damage" and damage ~= nil then
		numbers = string.format(
			" to=%s tower=%s towerHp=%d groupDps=%d heroes=%d fallSecs=%s towerDps=%d taken=%s hp=%d share=%.1f",
			tostring(damage.to or "-"),
			damage.tower or "-",
			math.floor(damage.towerHp or 0),
			math.floor(damage.groupDps or 0),
			damage.heroes or 0,
			damage.fallSecs ~= nil and string.format("%.1f", damage.fallSecs) or "-",
			math.floor(damage.towerDps or 0),
			damage.taken ~= nil and string.format("%.0f", damage.taken) or "-",
			math.floor(damage.health or 0),
			damage.hpShare or 0
		)
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s lane-switch-refused from=%d why=%s lanes=%s%s",
			now,
			ShortHeroName(bot),
			lane or 0,
			tostring(why or "-"),
			table.concat(parts, ","),
			numbers
		)
	)
end
-- The tower damage check of a switch to `t3` for this bot (LaneSwitchRules.TowerDamageOk; maintainer 2026-12-28, #614):
-- the heroes that would go are ours within NO_CREEP_WINDOW_RADIUS of this bot (the group at the held tower; their hits
-- after the T3's armor, Push.NoCreepWindowDps), the T3's damage per second on this bot as the no-creep hold reads it. Returns ok and the numbers
-- (a table for the refused line).
function Push.LaneSwitchTowerDamage(bot, t3)
	local groupDps, heroes = Push.NoCreepWindowDps(t3, bot)
	local okDps, towerDps = pcall(function()
		return bot:GetActualIncomingDamage(t3:GetAttackDamage(), DamageType.Physical)
			/ math.max(0.5, t3:GetSecondsPerAttack() or 1)
	end)
	local numbers = {
		tower = (string.gsub(t3:GetUnitName(), "npc_dota_", "")),
		towerHp = t3:GetHealth(),
		groupDps = groupDps or 0,
		heroes = heroes or 0,
		towerDps = okDps and type(towerDps) == "number" and towerDps or 0,
		health = bot:GetHealth(),
		hpShare = PushRules.TOWER_NO_CREEP_HP_SHARE,
	}
	local ok, fallSecs, taken = Push.LaneSwitchRules.TowerDamageOk(numbers)
	numbers.fallSecs, numbers.taken = fallSecs, taken
	return ok, numbers
end
-- High-ground no-creep hold (maintainer, live game 5037a70 63:19: "leave high ground, or move to nearby lane t3 if t2
-- already down and ally creep is there"). Gives this bot its order and returns act, extra for the hold's line:
--   switch-lane  a neighbouring lane's T3 whose T2 is down and whose backdoor protection a seen read shows off, our creeps
--                there or not (LaneSwitchRules.Pick, #614 decision 2026-12-28: "only to the lane near to it ... do not
--                cross to top lane t3. back off instead and do other things"; never back to the lane the team's fresh
--                switch came from), or the team's fresh switch
--                (Push.LaneSwitchFollow, pick=team): the team's switch record (Push.NoteLaneSwitch) moves the window and
--                the strength push to that lane and T3 (every pusher follows); this bot walks out of the T3's
--                reach + 200, or attacks it once our creeps are at it (TOWER_NO_CREEP_CREEP_RANGE) and it is in range;
--                once its push is on that lane, the hold lets it walk in and hit that T3 with no creeps
--                (Push.LaneSwitchGo, lane-switch-go) while the switch is fresh and no seen read shows it protected;
--   wait-creeps  creepsComing (ours within NO_CREEP_SWITCH_CREEP_RANGE of the held tower, on their way): it waits
--                just out of the tower's reach + 200 instead of leaving (they get there before a walk down and back);
--   leave-hg     down the ramp nearest the bot (the lane's T3 spot, Push.EnemyT3Info; a lane whose T3 is down first,
--                so the walk does not cross a standing T3's reach) to PushRules.LeaveHighGroundPoint; a bot already
--                that far down holds there (act=hold).
function Push.NoCreepLeaveHighGround(bot, lane, tower, creepsComing)
	-- No switch, no wait and no walk off while the base is the push's (Push.NoCreepBaseBlock, headless game 296).
	local baseAct, baseExtra = Push.NoCreepBaseBlock(bot, lane, tower)
	if baseAct ~= nil then
		return baseAct, baseExtra
	end
	if creepsComing then
		local towerLoc = tower:GetLocation()
		bot:Action_MoveToLocation(
			Fu.AdjustLocationWithOffsetTowardsFountain(towerLoc, TowerReach(bot, tower) + PushRules.STEP_OUT_PAST_REACH)
		)
		return "wait-creeps", ""
	end
	local lanes = Push.NoCreepSwitchLanes(tower:GetLocation())
	-- The lane a fresh team switch came from, while this bot is on the switch's lane: no own pick back to it.
	local record = Push.LaneSwitchRecord()
	local avoid = nil
	if record ~= nil and record.lane == lane and Push.LaneSwitchRules.Fresh(record, DotaTime()) then
		avoid = record.from
	end
	local switchLane, refuseWhy = Push.LaneSwitchRules.Pick(lane, lanes, avoid)
	-- The team's fresh switch wins over this bot's own pick (PR #327 item 23: one lane for the whole team).
	local teamLane, teamT3 = Push.LaneSwitchFollow(lane, "hold")
	local pick = "own"
	if teamLane ~= nil then
		switchLane, pick = teamLane, "team"
	end
	-- The tower damage check (maintainer 2026-12-28, #614: "keep the tower damage check for the decision whether to switch
	-- lane or back off"): a switch whose T3 would hit this bot too hard is refused, and the bot backs off.
	-- Only on this bot's own pick, which writes the team's record: a bot that follows the team's switch was sent by a
	-- pick that passed it, and its T3 may be in fog by then (no damage read).
	local damage = nil
	if switchLane ~= nil and pick == "own" then
		local damageOk
		damageOk, damage = Push.LaneSwitchTowerDamage(bot, lanes[switchLane].t3)
		if not damageOk then
			damage.to, refuseWhy, switchLane = switchLane, "tower-damage", nil
		end
	end
	if switchLane == nil then
		Push.LogLaneSwitchRefused(bot, lane, lanes, refuseWhy, avoid, damage)
	end
	if switchLane ~= nil then
		local t3 = teamT3 or lanes[switchLane].t3
		Push.NoteLaneSwitch(bot, lane, switchLane, t3)
		local t3Loc = t3:GetLocation()
		local attackRange = bot:GetAttackRange()
		local creepsAt = false
		for _, creep in ipairs(GetUnitList(UnitType.AlliedCreeps) or {}) do
			if
				creep ~= nil
				and not creep:IsNull()
				and creep:IsAlive()
				and creep:IsCreep()
				and GetUnitToLocationDistance(creep, t3Loc) <= PushRules.TOWER_NO_CREEP_CREEP_RANGE
			then
				creepsAt = true
				break
			end
		end
		if creepsAt and GetUnitToUnitDistance(bot, t3) <= attackRange + 150 then
			bot:Action_AttackUnit(t3, true)
		elseif creepsAt then
			bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(t3Loc, attackRange))
		else
			bot:Action_MoveToLocation(
				Fu.AdjustLocationWithOffsetTowardsFountain(t3Loc, TowerReach(bot, t3) + PushRules.STEP_OUT_PAST_REACH)
			)
		end
		return "switch-lane",
			string.format(
				" lane=%d tower=%s pick=%s",
				switchLane,
				(string.gsub(t3:GetUnitName(), "npc_dota_", "")),
				pick
			)
	end
	-- The ramp nearest the bot: the lane T3 spot closest to it.
	local spots = Push.EnemyT3Info()
	local rampLane, rampSpot, rampDist, rampDown = nil, nil, math.huge, false
	for laneId, info in pairs(spots or {}) do
		if info.spot ~= nil then
			local dist = GetUnitToLocationDistance(bot, Vector(info.spot.x, info.spot.y, 0))
			local down = info.t3Down == true
			if (down and not rampDown) or (down == rampDown and dist < rampDist) then
				rampLane, rampSpot, rampDist, rampDown = laneId, info.spot, dist, down
			end
		end
	end
	local fountain = Fu.GetTeamFountain()
	if rampSpot == nil or fountain == nil then
		bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), 1600))
		return "leave-hg", " ramp=-"
	end
	-- Our side of that lane: the lane point 0.1 either side of the spot that is nearer our fountain.
	local spotVec = Vector(rampSpot.x, rampSpot.y, 0)
	local okAmount, along = pcall(GetAmountAlongLane, rampLane, spotVec)
	local amount = okAmount and type(along) == "table" and along.amount or 0.5
	local lower = GetLocationAlongLane(rampLane, math.max(0, amount - 0.1))
	local upper = GetLocationAlongLane(rampLane, math.min(1, amount + 0.1))
	local toward = getLocationToLocationDistance(lower, fountain) <= getLocationToLocationDistance(upper, fountain)
			and lower
		or upper
	local botLoc = bot:GetLocation()
	local x, y, done = PushRules.LeaveHighGroundPoint(
		rampSpot,
		{ x = toward.x, y = toward.y },
		{ x = botLoc.x, y = botLoc.y },
		PushRules.T3_REACH
	)
	if done or x == nil then
		bot:Action_MoveToLocation(botLoc)
		return "hold", string.format(" ramp=%d", rampLane)
	end
	bot:Action_MoveToLocation(Vector(x, y, botLoc.z))
	return "leave-hg", string.format(" ramp=%d to=%d,%d", rampLane, math.floor(x), math.floor(y))
end
-- The tower damage check reads the held tower first (LaneSwitchRules.StayHere; headless game 299 t=2522, fallSecs=6.6 at
-- the mid T3, switch to the bottom T3 3093 away): when the hold's own read (Push.TowerLastHitDamage: the hits the bots
-- at the tower land in TOWER_NO_CREEP_FALL_SECONDS; never the check's estimate, headless game 303) takes it within
-- STAY_FALL_SECONDS, this bot gets there before it falls and passes the check on it, the bot hits it (act=finish-here)
-- and no switch is picked or followed. Called by Push.TowerNoCreepHoldThink before the out / hold band (headless game
-- 304). Hits that land (LaneSwitchRules.StayReal, #615): in reach STAY_REAL_AFTER s with no measured loss ends the stay
-- (act=finish-end why=no-real-damage; no stay at that tower for STAY_END_SECONDS); under the Glyph the bot waits out of
-- reach (glyph=1). Returns act, extra or nil. The hold's line: tower-no-creep-hold act=finish-here holdFall= arrive=
-- glyph= real5s= checkFall= taken= share=. A stay answer (bot._stayHere) lets the tower back-off walk-out yield
-- (Push.StayDeflectYield); when this function drops a stay it gave within the last STAY_DEFLECT_FRESH s, one line says
-- why (Push.NoCreepStayStop).
function Push.NoCreepStayHere(bot, tower, holdFallSecs)
	local now = DotaTime()
	if holdFallSecs == nil or holdFallSecs > Push.LaneSwitchRules.STAY_FALL_SECONDS then
		return Push.NoCreepStayStop(bot, tower, now, "hold-fall", holdFallSecs)
	end
	if not tower:CanBeSeen() then
		return Push.NoCreepStayStop(bot, tower, now, "unseen", holdFallSecs)
	end
	local ended = bot._stayEnded
	if ended ~= nil and ended.tower == tower and now < ended.untilAt then
		return nil
	end
	-- Not while this bot's window-end walk home runs (headless game 307 t=1884).
	if Push.WindowEndWalkOn(bot, now) then
		return Push.NoCreepStayStop(bot, tower, now, "walk-home", holdFallSecs)
	end
	local real5s = Push.TowerRealDamage5s(tower)
	local speed = bot:GetCurrentMovementSpeed()
	local arriveSecs = math.max(0, GetUnitToUnitDistance(bot, tower) - TowerReach(bot, tower))
		/ ((speed ~= nil and speed > 0) and speed or 300)
	local damageOk, damage = Push.LaneSwitchTowerDamage(bot, tower)
	local stayOk = Push.LaneSwitchRules.StayHere({
		holdFallSecs = holdFallSecs,
		damageOk = damageOk,
		arriveSecs = arriveSecs,
		hpRatio = tower:GetHealth() / math.max(1, tower:GetMaxHealth()),
		real5s = real5s,
	})
	if not stayOk or not Push.StayT4Safe(tower) then
		bot._stayReach = nil
		local why = not damageOk and "damage-check" or (not stayOk and "stay-rule" or "t4-unsafe")
		return Push.NoCreepStayStop(bot, tower, now, why, holdFallSecs, real5s)
	end
	-- Hits that land (LaneSwitchRules.StayReal): the time in reach of this tower, the Glyph, the measured loss.
	local inReach = bot._stayReach
	if arriveSecs > 0 then
		inReach = nil
	elseif inReach == nil or inReach.tower ~= tower then
		inReach = { tower = tower, since = now }
	end
	bot._stayReach = inReach
	local realAct = Push.LaneSwitchRules.StayReal({
		glyph = tower:HasModifier("modifier_fountain_glyph"),
		inReachSecs = inReach ~= nil and now - inReach.since or nil,
		real5s = real5s,
	})
	if realAct == "no-real-damage" then
		bot._stayEnded = { tower = tower, untilAt = now + Push.LaneSwitchRules.STAY_END_SECONDS }
		bot._stayReach = nil
		bot._stayHere = nil
		return "finish-end",
			string.format(" why=no-real-damage holdFall=%.1f inReach=%.1f real5s=0", holdFallSecs, now - inReach.since)
	end
	if realAct == "glyph-wait" then
		if inReach ~= nil then
			inReach.since = now
		end
		bot:Action_MoveToLocation(
			Fu.AdjustLocationWithOffsetTowardsFountain(
				tower:GetLocation(),
				TowerReach(bot, tower) + PushRules.STEP_OUT_PAST_REACH
			)
		)
		-- Under the Glyph the stay walks out of reach itself: no back-off yield.
		bot._stayHere = nil
	else
		bot:Action_AttackUnit(tower, true)
		bot._stayHere = { tower = tower, at = now, towerHp = tower:GetHealth() }
	end
	return "finish-here",
		string.format(
			" holdFall=%.1f arrive=%.1f glyph=%d real5s=%s checkFall=%s taken=%s share=%d",
			holdFallSecs,
			arriveSecs,
			realAct == "glyph-wait" and 1 or 0,
			real5s ~= nil and string.format("%.0f", real5s) or "-",
			damage.fallSecs ~= nil and string.format("%.1f", damage.fallSecs) or "-",
			damage.taken ~= nil and string.format("%.0f", damage.taken) or "-",
			math.floor((damage.hpShare or 0) * (damage.health or 0))
		)
end
-- Push.NoCreepStayHere drops a stay: when this bot's last finish-here answer on `tower` is at most STAY_DEFLECT_FRESH s
-- old, one line names why (#327 item 62: game 314 t=2907-2911 three finish-here bots turned to other work with no line
-- saying what ended the stay). why: hold-fall (the hold's read is over STAY_FALL_SECONDS or gone), unseen, walk-home,
-- damage-check (this bot fails the tower damage check), stay-rule (LaneSwitchRules.StayHere: the tower not hit yet, or
-- the bot can't get there before it falls), t4-unsafe. A finish-end line (no real damage) has its own act. Once per 3 s
-- per bot. Returns nil.
-- Line: [SHy-PUSH] stay-stop why= tower= towerHp= was= holdFall= real5s= age=.
function Push.NoCreepStayStop(bot, tower, now, why, holdFallSecs, real5s)
	local stay = Push.StayFresh(bot, tower, now)
	bot._stayHere = nil
	-- At most once per 3 s per bot: a stay flipping around its bounds would print every other think.
	if stay == nil or now < (bot._stayStopLogAt or -999) then
		return nil
	end
	bot._stayStopLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s stay-stop why=%s tower=%s towerHp=%d was=%d holdFall=%s real5s=%s age=%.1f",
			now,
			ShortHeroName(bot),
			why,
			(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
			tower:GetHealth(),
			stay.towerHp or -1,
			holdFallSecs ~= nil and string.format("%.1f", holdFallSecs) or "-",
			real5s ~= nil and string.format("%.0f", real5s) or "-",
			now - stay.at
		)
	)
	return nil
end
-- This bot's last finish-here answer when it is on `tower` and fresh (LaneSwitchRules.StayDeflectYields), else nil.
function Push.StayFresh(bot, tower, now)
	local stay = bot._stayHere
	if stay == nil then
		return nil
	end
	local s = { stayTower = stay.tower, stayAt = stay.at, tower = tower, now = now }
	return Push.LaneSwitchRules.StayDeflectYields(s) and stay or nil
end
-- The item think asks (ability_item_usage_generic.lua Usage.DeflectStayYield): does this bot's tower back-off
-- walk-out (no creep of ours to click while `tower` shoots it) yield to its stay on that tower
-- (LaneSwitchRules.StayDeflectYields, #327 item 62)? The deflect's own escape yields (retreat, channel, under 40% HP)
-- come first, and Push.PushThink's own step-out (the tower on the bot with it under 60% HP, or 5 s of tower hits over
-- 40% of its HP) runs before the no-creep hold and returns, so the stay never keeps a bot in reach past those. Line (once per 3 s per bot): [SHy-PUSH] stay-deflect-yield tower= towerHp= was= hp= dist= reach= age=.
function Push.StayDeflectYield(bot, tower)
	local now = DotaTime()
	local stay = Push.StayFresh(bot, tower, now)
	if stay == nil then
		return false
	end
	if now >= (bot._stayDeflectLogAt or -999) then
		bot._stayDeflectLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s stay-deflect-yield tower=%s towerHp=%d was=%d hp=%.2f dist=%d reach=%d age=%.1f",
				now,
				ShortHeroName(bot),
				(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				tower:GetHealth(),
				stay.towerHp or -1,
				Fu.GetHP(bot),
				math.floor(GetUnitToUnitDistance(bot, tower)),
				math.floor(TowerReach(bot, tower)),
				now - stay.at
			)
		)
	end
	return true
end
-- This bot's window-end walk home runs: push.lua's window-end withdraw (bot._windowEndWithdraw, active within the last
-- second, as FarmMode.WindowEndWalkStarting) or the farm mode's withdraw walk (bot._farmWithdrawUntil).
function Push.WindowEndWalkOn(bot, now)
	local windowEnd = bot._windowEndWithdraw
	if windowEnd ~= nil and windowEnd.active == true and now - (windowEnd.at or -999) <= 1 then
		return true
	end
	return (bot._farmWithdrawUntil or -1) > now
end
-- A stay at an enemy T4 only where #615's finishing-T4 rule (OpenLaneRules.FinishT4: "if the group can bring t4 down
-- safely, then continue before switching", maintainer 2026-12-28) says the group finishes it: headless game 307 t=3063
-- stayed at badguys_tower4 `towerHp=2600` with nobody hitting. Its read (Push.OpenLaneFinishT4Read) and rule come
-- with #615; without them a T4 is decided by LaneSwitchRules.StayHere alone. Not a T4: true.
function Push.StayT4Safe(tower)
	if not PushRules.IsT4Name(tower:GetUnitName()) then
		return true
	end
	local openLane = Push.OpenLane
	local rules = openLane ~= nil and openLane.Rules or nil
	if Push.OpenLaneFinishT4Read == nil or rules == nil or rules.FinishT4 == nil then
		return true
	end
	local ok, read = pcall(Push.OpenLaneFinishT4Read)
	if not ok or read == nil or read.tower ~= (string.gsub(tower:GetUnitName(), "npc_dota_", "")) then
		return false
	end
	local okRule, finishing = pcall(rules.FinishT4, read)
	return okRule and finishing == true
end
-- The dead window's T4 follows #615's T4 rule (OpenLane.T4Allowed: "t4 only if 4 enemies down and death timer is
-- enough", or the group finishes a T4 it can take safely; maintainer 2026-12-28). Headless game 307 t=3370 and t=4808:
-- `window-lane lane=3 why=pick window=dead2 target=badguys_tower4` with most of theirs alive. True: the rule refuses
-- this T4 (a target that is not a T4, or a build without #615's rule: false). Line: #615's [SHy-PUSH] t4-skip / t4-take
-- src=window (OpenLane.LogT4; to=- here: the gate's own line names the lane taken instead).
-- src: the line's src= (default "window"; "base-first": the base-first T4, Push.BaseFirstT4Refused). The
-- answer is kept for the frame per team, src and T4 (one DotaTime() value): the target pick asks it for each T4 on
-- every pick, and #615's T4Allowed / LogT4 run once per frame at most (T4Allowed's own read is per READ_SECONDS).
Push.t4RuleFrame = {}
function Push.WindowT4Refused(target, bot, src)
	if target == nil or target:IsNull() or not PushRules.IsT4Name(target:GetUnitName()) then
		return false
	end
	local openLane = Push.OpenLane
	if openLane == nil or openLane.T4Allowed == nil then
		return false
	end
	src = src or "window"
	local team, now = GetTeam(), DotaTime()
	local frame = Push.t4RuleFrame[team]
	if frame == nil or frame.at ~= now then
		frame = { at = now }
		Push.t4RuleFrame[team] = frame
	end
	local bySrc = frame[src]
	if bySrc == nil then
		bySrc = {}
		frame[src] = bySrc
	end
	local known = bySrc[target]
	if known ~= nil then
		return known
	end
	local who = bot or GetBot()
	local ok, allowed, why, read = pcall(openLane.T4Allowed, who)
	if not ok then
		bySrc[target] = false
		return false
	end
	if openLane.LogT4 ~= nil then
		pcall(openLane.LogT4, src, allowed == true, tostring(why or "-"), read, target, nil, who)
	end
	bySrc[target] = allowed ~= true
	return allowed ~= true
end
-- The base-first T4 follows the same rule in any window: the window's target (Push.WindowBaseFirstT4) and a bot's own
-- pick (getBuildingCost: TempoRules.BaseTowerCost with Push.BaseFirstFit's fits). Game 314 t=2983-2985: the wipe window's
-- `window-target why=base-first target=goodguys_tower4` and `base-target-pick ... why=base-first` from primal_beast, puck
-- and bloodseeker, with no t4-take line.
-- True: the rule refuses this T4, so the pick costs it as a plain base tower (fits = false). Not the Ancient (no T4
-- name). Without #615's rule: false, as before. Line: [SHy-PUSH] t4-skip / t4-take src=base-first.
function Push.BaseFirstT4Refused(building, bot)
	return Push.WindowT4Refused(building, bot, "base-first")
end
-- An enemy barracks stands; kept for the frame per team (one DotaTime() value), as the pick asks it per T4 candidate.
Push.raxStandingFrame = {}
function Push.EnemyRaxStanding()
	local team, now = GetTeam(), DotaTime()
	local frame = Push.raxStandingFrame[team]
	if frame ~= nil and frame.at == now then
		return frame.standing
	end
	local standing = false
	local enemyTeam = GetOpposingTeam()
	for barracksId = 0, 5 do
		local barracks = GetBarracks(enemyTeam, barracksId)
		if barracks ~= nil and barracks:IsAlive() then
			standing = true
			break
		end
	end
	if frame == nil then
		frame = {}
		Push.raxStandingFrame[team] = frame
	end
	frame.at, frame.standing = now, standing
	return standing
end
-- The plain push pick's T4 follows #615's T4 rule while a barracks stands (PushRules.PickT4Exempt; game 335 t=2889 and
-- t=3323: `base-target-pick goodguys_tower4 why=t4-only` and `t4-direct-hit` with no t4-take line). pickPushTarget
-- prices such a T4 out (and drops a lock on it), and Push.T4DirectHitThink does not hit it from the lock. windowT4:
-- this lane's T4 window target (Push.WindowT4), whose own gate decided it. Only for a T4: one name check otherwise.
-- Returns refused, t4rule (the pick line's t4rule=: take | skip | window | no-rax | off | -). The rule's answer is
-- kept for the frame per team (Push.WindowT4Refused), its line: [SHy-PUSH] t4-skip / t4-take src=pick.
function Push.PickT4Refused(building, bot, windowT4)
	if building == nil or building:IsNull() or not PushRules.IsT4Name(building:GetUnitName()) then
		return false, "-"
	end
	local openLane = Push.OpenLane
	local exempt = PushRules.PickT4Exempt({
		isT4 = true,
		windowOwn = windowT4 ~= nil and windowT4 == building,
		raxStanding = Push.EnemyRaxStanding(),
		ruleLoaded = openLane ~= nil and openLane.T4Allowed ~= nil,
	})
	if exempt ~= nil then
		return false, exempt
	end
	if Push.WindowT4Refused(building, bot, "pick") then
		return true, "skip"
	end
	return false, "take"
end
-- The dead2 / dead3 window's gate (Push.DeadHgTarget, defined above) refuses such a T4 too: the window takes another
-- lane's building that goes (Push.DeadHgWindowCheck's swap, window-lane why=hg-gate), or it ends (advantage.deadHgEnd,
-- the back-off), or does not start (Push.DeadHgRead). The gate's lines say why=t4-rule (advantage-skip), a skip like
-- hg-not-ready for the window's end (Push.IsDeadHgSkip: no keep, PushRules.WindowEndReason hgSkip). Wrapped here,
-- after their definitions, so the gate itself stays as it is; every caller goes through the Push table.
do
	local isDeadHgSkip = Push.IsDeadHgSkip
	function Push.IsDeadHgSkip(why)
		return why == "t4-rule" or isDeadHgSkip(why)
	end
	local deadHgTarget = Push.DeadHgTarget
	function Push.DeadHgTarget(group, target, why, respawnLeft, adv)
		local go, gateWhy, eta, here = deadHgTarget(group, target, why, respawnLeft, adv)
		if go and Push.WindowT4Refused(target) then
			return false, "t4-rule", eta, here
		end
		return go, gateWhy, eta, here
	end
end
-- The high-ground no-creep hold at a T3 while the base is the push's (LaneSwitchRules.BaseBlock; headless game 296
-- t=3739-3743): no lane switch, no creep wait and no walk off the high ground. The bot hits the base target (its
-- finish's T4, the nearest T4 within BASE_T4_NEAR, else the window's target or the open Ancient) when it can be
-- attacked and no backdoor protection is on, else it stands. Returns act, extra ("base-hit" / "base-hold", " why=
-- target=") or nil (no block). Line: the hold's own tower-no-creep-hold act=base-hit|base-hold why= target=, and
-- [SHy-PUSH] lane-switch-refused why=base-<why> (Push.LogLaneSwitchRefused, once per 5 s per bot).
function Push.NoCreepBaseBlock(bot, lane, tower)
	local towerName = tower:GetUnitName()
	local enemy = GetOpposingTeam()
	local nearT4, nearT4Dist = nil, nil
	for _, id in ipairs({ TOWER_BASE_1, TOWER_BASE_2 }) do
		local t4 = GetTower(enemy, id)
		if Push.IsBuildingStanding(t4) then
			local dist = GetUnitToUnitDistance(bot, t4)
			if nearT4Dist == nil or dist < nearT4Dist then
				nearT4, nearT4Dist = t4, dist
			end
		end
	end
	local hold = bot._finishHold
	local finishT4 = hold ~= nil
		and Push.IsBuildingStanding(hold.tower)
		and PushRules.IsT4Name(hold.tower:GetUnitName())
		and hold.tower
	local adv = advantageByTeam[GetTeam()]
	local windowTarget = Push.AdvantageActive(GetTeam())
			and adv ~= nil
			and Push.IsBuildingStanding(adv.laneTarget)
			and adv.laneTarget
		or nil
	local windowBase = windowTarget ~= nil
		and (PushRules.IsT4Name(windowTarget:GetUnitName()) or PushRules.IsFortName(windowTarget:GetUnitName()))
	local ancient = GetAncient(enemy)
	local fortOpen = nearT4 == nil and Push.FortOpen(ancient)
	local why = Push.LaneSwitchRules.BaseBlock({
		heldT4 = PushRules.IsT4Name(towerName),
		finishT4 = finishT4 ~= false and finishT4 ~= nil,
		t4Dist = nearT4Dist,
		windowBase = windowBase,
		fortOpen = fortOpen,
	})
	if why == nil then
		return nil
	end
	local target = nil
	if why == "t4-finish" then
		target = finishT4
	elseif why == "t4-near" then
		target = nearT4
	elseif why == "base-window" then
		target = windowTarget
	else
		target = ancient
	end
	Push.LogLaneSwitchRefused(bot, lane, nil, "base-" .. why)
	local name = target ~= nil and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-"
	if target ~= nil and Fu.CanBeAttacked(target) and not Push.HasBackdoorProtect(target) then
		bot:Action_AttackUnit(target, true)
		return "base-hit", string.format(" why=%s target=%s", why, name)
	end
	bot:Action_MoveToLocation(bot:GetLocation())
	return "base-hold", string.format(" why=%s target=%s", why, name)
end
-- The tower values from bots/lib/data/game_values.lua, read once (false: the file is missing in this build; the
-- window walk's gate then says no-data and the hold read keeps the hold).
function Push.WindowGameValues()
	if Push.gameValues == nil then
		local okData, values = pcall(require, GetScriptDirectory() .. "/lib/data/game_values")
		Push.gameValues = okData and type(values) == "table" and values or false
	end
	return Push.gameValues
end
-- A group's read on a window target (the window walk and the window's hold read, #405): units (ours), the target
-- tower and its values (game_values.lua Tower[tier]). Returns their attack damage on it per second after its armor
-- (TempoRules.HeroBuildingDmg5s / 5), how many heroes that is, and their mean walk in seconds into attack range (the
-- straight line x WINDOW_ADVANCE_PATH_FACTOR; nil: no hero read). A unit whose reads fail is left out.
function Push.WindowGroupRead(units, target, towerValues)
	local armor = towerValues ~= nil and towerValues.ArmorPhysical or 0
	local armorShare = 1 - 0.06 * armor / (1 + 0.06 * math.abs(armor))
	local hits, walkSum = {}, 0
	for _, ally in ipairs(units) do
		if ally ~= nil and not ally:IsNull() and ally:IsAlive() and not ally:IsIllusion() then
			local okHit, hit, allyWalk = pcall(function()
				local reach = ally:GetAttackRange() + ally:GetBoundingRadius()
				return {
					damage = (ally:GetAttackDamage() or 0) * armorShare,
					secondsPerAttack = ally:GetSecondsPerAttack() or 1,
				},
					math.max(0, GetUnitToUnitDistance(ally, target) * PushRules.WINDOW_ADVANCE_PATH_FACTOR - reach)
						/ math.max(100, ally:GetCurrentMovementSpeed() or 0)
			end)
			if okHit and type(hit) == "table" and type(allyWalk) == "number" then
				hits[#hits + 1] = hit
				walkSum = walkSum + allyWalk
			end
		end
	end
	local heroes = #hits
	return TempoRules.HeroBuildingDmg5s(hits) / 5, heroes, heroes > 0 and walkSum / heroes or nil
end
-- The window walk to a far or unseen outer tower (#405, game 236 18:28-18:51; PushRules.WindowAdvance): in a window on
-- this lane whose target is a T1 or T2, the group walks to it when it would take it on arrival, instead of waiting for
-- creeps at our lane front (which was at our own T2). The group's read is ours within 1600 of this bot: their attack
-- damage on the tower after its armor, their mean walk (straight line x WINDOW_ADVANCE_PATH_FACTOR) into attack range.
-- An unseen tower is not asked anything (the engine refuses or fakes reads on unseen units, docs/BOT_API_RUNTIME.md):
-- its HP, armor and damage come from bots/lib/data/game_values.lua (StatusHealth, ArmorPhysical, TowerDps; from
-- npc_units.txt); a seen one gives its HP. The walk goes to the push's approach spot (the tower, our attack range
-- toward our fountain); once the tower is seen within WINDOW_ADVANCE_NEAR the push's own steps take it. Returns true
-- when it gave an order. Line (on a change of act / why, else every 5s per bot, only while the window's target is out
-- of the push's reach): [SHy-PUSH] window-advance act=walk|skip why= lane= target= dist= seen= left= fallSecs= dps=
-- heroes= walk= towerHp= hp=.
function Push.WindowAdvanceThink(bot, lane)
	local windowOn, windowLeft, target = Push.AdvantageWindowOnLane(lane)
	if not windowOn or target == nil then
		return false
	end
	-- The tier from the name: no other read on a tower that may be unseen.
	local name = target:GetUnitName()
	local tier = tonumber(string.match(name, "_tower(%d)"))
	local seen = target:CanBeSeen()
	local dist = GetUnitToUnitDistance(bot, target)
	-- The gate's first answers (not-outer, near) before the reads below: at the tower this runs every think.
	if tier ~= 1 and tier ~= 2 or seen and dist <= PushRules.WINDOW_ADVANCE_NEAR then
		return false
	end
	local GameValues = Push.WindowGameValues()
	local towerValues = GameValues and GameValues.Tower ~= nil and GameValues.Tower[tier] or nil
	local enemiesNear = 0
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemiesNear = enemiesNear + 1
		end
	end
	local s = {
		window = true,
		tier = tier,
		dist = dist,
		seen = seen,
		enemiesNear = enemiesNear,
		recentlyHit = bot:WasRecentlyDamagedByAnyHero(3),
		creepsOnMe = bot:WasRecentlyDamagedByCreep(1.0),
		hp = Fu.GetHP(bot),
		alliesNear = #(Fu.GetAlliesNearLoc(bot:GetLocation(), 1600) or {}),
		hasData = towerValues ~= nil,
	}
	local act, why, fallSecs = nil, PushRules.WindowAdvanceGate(s), nil
	if why == "no-window" or why == "not-outer" or why == "near" then
		return false
	end
	local dps, heroes, walk = 0, 0, nil
	if why == nil then
		dps, heroes, walk =
			Push.WindowGroupRead(Fu.GetAlliesNearLoc(bot:GetLocation(), 1600) or {}, target, towerValues)
		local okTowerDps, towerDps = pcall(function()
			return bot:GetActualIncomingDamage(GameValues.TowerDps(tier) or 0, DAMAGE_TYPE_PHYSICAL)
		end)
		s.windowLeft = windowLeft
		s.windowDps = dps
		s.heroes = heroes
		s.walk = walk
		s.towerHp = seen and target:GetHealth() or towerValues.StatusHealth
		s.towerDps = okTowerDps and type(towerDps) == "number" and towerDps or 0
		s.health = bot:GetHealth()
		-- Backdoor protection: the T2s have it, the T1s not (npc_units.txt; as Push.TowerNoCreepHoldThink).
		s.backdoor = tier >= 2
		act, why, fallSecs = PushRules.WindowAdvance(s)
	end
	local now = DotaTime()
	local logKey = tostring(act) .. "|" .. tostring(why)
	-- A change prints at once unless the last line is under a second old (the gate's enemies / creeps can flip).
	if
		(
			bot._windowAdvanceLogKey ~= logKey and now >= (bot._windowAdvanceLogAt or -999) - 4
			or now >= (bot._windowAdvanceLogAt or -999)
		) and not Fu.IsMeepoClone(bot)
	then
		bot._windowAdvanceLogKey, bot._windowAdvanceLogAt = logKey, now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-advance act=%s why=%s lane=%s target=%s dist=%d seen=%s left=%s fallSecs=%s dps=%d heroes=%d walk=%s towerHp=%s hp=%.2f",
				now,
				ShortHeroName(bot),
				act or "skip",
				tostring(why),
				tostring(lane),
				(string.gsub(name, "npc_dota_", "")),
				math.floor(dist),
				tostring(seen),
				windowLeft ~= nil and string.format("%.0f", windowLeft) or "-",
				fallSecs ~= nil and string.format("%.1f", fallSecs) or "-",
				math.floor(dps),
				heroes,
				walk ~= nil and string.format("%.1f", walk) or "-",
				s.towerHp ~= nil and tostring(math.floor(s.towerHp)) or "-",
				s.hp
			)
		)
	end
	if act ~= "walk" then
		return false
	end
	-- A building's location reads in fog (global_overrides.lua answers nil only for an unseen non-building).
	local towerLoc = target:GetLocation()
	if towerLoc == nil then
		return false
	end
	-- A held step from before the walk (Push.StepHoldThink) would order the old step again: it ends here.
	bot._stepHold = nil
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(towerLoc, bot:GetAttackRange())
	bot:Action_MoveToLocation(add(spot, RandomVector(50)))
	return true
end
-- The window's hold read (#405, PushRules.WindowHoldDrop; maintainer, 2026-12-23: "yes drop if the reading after
-- headcount reassigned will not reach the push target"). Per team, from any bot's push desire (GetPushDesireHelper),
-- so it is read again while the bots are out of push mode too. The push group is our heroes alive and not in a defend
-- mode (Fu.IsDefending: a bot that went to defend is out of it, whoever sent it); a human counts while alive. It is
-- read on the window's first target, on a new target, and on a headcount that changed and stayed
-- PushRules.WINDOW_HOLD_SETTLE seconds, and while dropped every PushRules.WINDOW_HOLD_DROPPED_REREAD seconds
-- (PushRules.WindowHoldReread); between those the last read stands (adv.hold).
-- The read is the window walk's own (Push.WindowGroupRead, PushRules.TowerNoCreepWindowGo) on the whole group: its
-- damage on the target after armor, its mean walk, the tower's HP (seen) or game_values.lua's (unseen), the backdoor
-- protection of a T2 with no creep of ours within 900 of it (npc_abilities.txt backdoor_protection radius 900), the
-- tower's hits on the group's mean HP. Returns true while the hold is dropped (adv.holdDropped, which also ends the
-- window for Push.AdvantageActive's readers). Line (per team, on a read of a T1/T2 target whose answer, headcount or
-- target changed):
-- [SHy-PUSH] window-drop|window-hold why= group= need= lane= target= seen= left= fallSecs= dps= walk= towerHp= was=.
function Push.WindowHoldTick(bot, adv)
	-- The hold read starts again with each window: a hold kept from another window (its startAt) is cleared.
	if adv ~= nil and adv.hold ~= nil and adv.hold.startAt ~= adv.startAt then
		adv.hold, adv.holdDropped = nil, nil
	end
	if adv == nil or adv.desire == nil or adv.lane == nil then
		return false
	end
	local target = Push.IsBuildingStanding(adv.laneTarget) and adv.laneTarget or nil
	if target == nil then
		adv.holdDropped = nil
		return false
	end
	local now = DotaTime()
	local h = adv.hold
	if h ~= nil and now - (h.at or -999) < 0.5 then
		return adv.holdDropped == true
	end
	local members = {}
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() and not Fu.IsDefending(member) then
			members[#members + 1] = member
		end
	end
	local group = #members
	local name = target:GetUnitName()
	local reread, since = PushRules.WindowHoldReread(h, group, name, now)
	if h == nil then
		h = { startAt = adv.startAt }
		adv.hold = h
	end
	h.at = now
	if not reread then
		h.pending, h.pendingSince = since ~= nil and group or nil, since
		return adv.holdDropped == true
	end
	local wasGroup, wasTarget, wasDropped = h.group, h.target, adv.holdDropped == true
	h.group, h.target, h.readAt, h.pending, h.pendingSince = group, name, now, nil, nil
	-- The tier from the name: no other read on a tower that may be unseen.
	local tier = tonumber(string.match(name, "_tower(%d)"))
	local seen = target:CanBeSeen()
	local near = false
	if seen then
		for _, member in ipairs(members) do
			if GetUnitToUnitDistance(member, target) <= PushRules.WINDOW_ADVANCE_NEAR then
				near = true
				break
			end
		end
	end
	local GameValues = Push.WindowGameValues()
	local towerValues = GameValues and GameValues.Tower ~= nil and tier ~= nil and GameValues.Tower[tier] or nil
	local s = { tier = tier, near = near, group = group, hasData = towerValues ~= nil, windowLeft = adv.minLeft }
	if (tier == 1 or tier == 2) and towerValues ~= nil then
		s.windowDps, s.heroes, s.walk = Push.WindowGroupRead(members, target, towerValues)
		s.towerHp = seen and target:GetHealth() or towerValues.StatusHealth
		local incoming, health, read = 0, 0, 0
		for _, member in ipairs(members) do
			local okTowerDps, towerDps = pcall(function()
				return member:GetActualIncomingDamage(GameValues.TowerDps(tier) or 0, DAMAGE_TYPE_PHYSICAL)
			end)
			if okTowerDps and type(towerDps) == "number" then
				incoming, health, read = incoming + towerDps, health + member:GetHealth(), read + 1
			end
		end
		s.towerDps = read > 0 and incoming / read or 0
		s.health = read > 0 and health / read or 0
		-- Backdoor protection: the T2s have it, the T1s not (npc_units.txt); a creep of ours within its 900 turns it off.
		s.backdoor = tier >= 2
		if s.backdoor then
			local towerLoc = target:GetLocation()
			for _, creep in ipairs(towerLoc ~= nil and GetUnitList(UnitType.AlliedCreeps) or {}) do
				if
					creep ~= nil
					and not creep:IsNull()
					and creep:IsAlive()
					and GetUnitToLocationDistance(creep, towerLoc) <= 900
				then
					s.backdoor = false
					break
				end
			end
		end
	end
	local dropped, why, fallSecs = PushRules.WindowHoldDrop(s)
	adv.holdDropped, h.dropped = dropped or nil, dropped
	if (tier == 1 or tier == 2) and (dropped ~= wasDropped or group ~= wasGroup or name ~= wasTarget) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-%s why=%s group=%d need=%d lane=%s target=%s seen=%s left=%s fallSecs=%s dps=%d walk=%s towerHp=%s was=%s by=%s",
				now,
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				dropped and "drop" or "hold",
				tostring(why),
				group,
				PushRules.WINDOW_ADVANCE_ALLIES,
				tostring(adv.lane),
				(string.gsub(name, "npc_dota_", "")),
				tostring(seen),
				adv.minLeft ~= nil and string.format("%.0f", adv.minLeft) or "-",
				fallSecs ~= nil and string.format("%.1f", fallSecs) or "-",
				math.floor(s.windowDps or 0),
				s.walk ~= nil and string.format("%.1f", s.walk) or "-",
				s.towerHp ~= nil and tostring(math.floor(s.towerHp)) or "-",
				wasGroup ~= nil and tostring(wasGroup) or "-",
				ShortHeroName(bot)
			)
		)
	end
	return dropped
end
-- The last tower step-out per team (#324): { at =, lane =, tower = }; a bot's own is bot._stepOutFrontHold (with x, y).
Push.stepOutFrontByTeam = {}
function Push.NoteStepOutFront(bot, lane, tower, x, y)
	local now = DotaTime()
	bot._stepOutFrontHold = { at = now, lane = lane, tower = tower, x = x, y = y }
	Push.stepOutFrontByTeam[GetTeam()] = { at = now, lane = lane, tower = tower }
end
-- The team's push lane switch (PR #327 item 23, maintainer 2026-12-24; bots/lib/systems/lane_switch_rules.lua): one
-- record per team, Fu.Utils.GameStates.pushLaneSwitch[team] = { lane =, from =, at =, target = (that lane's T3), by = },
-- that the advantage window (Push.NoteLaneSwitch, Push.StrengthLaneHint) and the strength push
-- (StrengthPush.FollowLaneSwitch) both take, so they agree. Game 216 t=2039-2045: the window on lane 1, the strength
-- push on lane 2, the hold's switch to lane 3; the window ended with neither of them on lane 3.
Push.LaneSwitchRules = require(GetScriptDirectory() .. "/lib/systems/lane_switch_rules")
-- #615's open-lane switch (bots/lib/systems/open_lane.lua, a creepless switch only with our creeps in their base and a
-- passed take check). Not on main until #615 merges: a guarded load, once at module load (not per think).
do
	local ok, openLane = pcall(require, GetScriptDirectory() .. "/lib/systems/open_lane")
	Push.OpenLane = ok and type(openLane) == "table" and openLane or nil
end
-- The tower is the live target of #615's open-lane switch on this lane (OpenLane.Target), so the no-creep hold leaves
-- it to the push (headless game 301 t=3184-3200: the lock chose goodguys_tower3_top, and the hold's act=leave-hg walked
-- the bot off it, its act=base-hit why=t4-near pulled the group to the T4 before).
-- The switch's own lane counts, not the bot's (#615's agent, games 365, 411, 416, 425, 434: in the second of a switch
-- the record is on the new lane while the bot's push mode is still on the old one, and the hold printed
-- `tower-no-creep-hold act=base-hit why=t4-near` at the switched T3 for 1-2 s; game 434's T3 was hit 4 s later). A bot
-- on another lane than the record's prints `[SHy-PUSH] open-lane-hold-skip lane= switch= tower=` (once per 5 s per bot).
function Push.OpenLaneTargetIs(bot, lane, tower)
	local openLane = Push.OpenLane
	if openLane == nil or openLane.Target == nil then
		return false
	end
	local record = openLane.Record ~= nil and openLane.Record(GetTeam()) or nil
	local switchLane = (record ~= nil and not record.ended and record.lane ~= nil) and record.lane or lane
	if openLane.Target(switchLane, bot) ~= tower then
		return false
	end
	if switchLane ~= lane and bot ~= nil then
		local now = DotaTime()
		if now >= (bot._openLaneHoldSkipLogAt or -999) then
			bot._openLaneHoldSkipLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s open-lane-hold-skip lane=%s switch=%s tower=%s",
					now,
					ShortHeroName(bot),
					tostring(lane),
					tostring(switchLane),
					(string.gsub(tower:GetUnitName(), "npc_dota_", ""))
				)
			)
		end
	end
	return true
end
function Push.LaneSwitchRecord()
	local states = Fu.Utils.GameStates
	local records = states ~= nil and states.pushLaneSwitch or nil
	return records ~= nil and records[GetTeam()] or nil
end
-- The fresh switch's lane and T3 for a reader on `lane` (nil: no lane yet), or nil: none fresh, its T3 down, or the
-- reader is already on that lane, or the reader's lane is not next to the switch's (#614 decision: top and bot never
-- follow each other). reader: "window" or "hold", for the line. Line (once per record and reader):
-- [SHy-PUSH] lane-switch-follow-skip why=not-neighbour reader= lane= (the reader's) to= (the record's) by=
Push.laneSwitchFollowSkipLogged = {}
function Push.LaneSwitchFollow(lane, reader)
	local record = Push.LaneSwitchRecord()
	if not Push.LaneSwitchRules.Fresh(record, DotaTime()) then
		return nil
	end
	local to, why = Push.LaneSwitchRules.Follow({
		record = record,
		now = DotaTime(),
		lane = lane,
		standing = Push.IsBuildingStanding(record.target),
	})
	if to == nil then
		if why ~= nil then
			local key = GetTeam() .. ":" .. tostring(reader or "-") .. ":" .. tostring(lane)
			if Push.laneSwitchFollowSkipLogged[key] ~= record.at then
				Push.laneSwitchFollowSkipLogged[key] = record.at
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s lane-switch-follow-skip why=%s reader=%s lane=%s to=%s by=%s",
						DotaTime(),
						GetTeam() == TEAM_DIRE and "dire" or "radiant",
						why,
						tostring(reader or "-"),
						tostring(lane or "-"),
						tostring(record.lane or "-"),
						tostring(record.by or "-")
					)
				)
			end
		end
		return nil
	end
	return to, record.target
end
-- The no-creep hold at the team's fresh switch target lets the push go in (LaneSwitchRules.Go, #614 decision: "switch to
-- destroy other lane t3 ... even if on that lane our creep wave is not there yet"): true means no hold, the push walks
-- to the T3 and hits it. A seen read with the backdoor protection or Glyph back on holds again. Line (once per 3s per
-- bot): [SHy-PUSH] lane-switch-go tower= towerHp= lane= from= by= age= seen= dist=
function Push.LaneSwitchGo(bot, lane, tower)
	local record = Push.LaneSwitchRecord()
	local now = DotaTime()
	if record == nil or record.target ~= tower then
		return false
	end
	local seen = tower:CanBeSeen() == true
	local ok = Push.LaneSwitchRules.Go({
		record = record,
		now = now,
		lane = lane,
		isTarget = true,
		seen = seen,
		protected = seen and Push.HasBackdoorProtect(tower),
	})
	if not ok then
		return false
	end
	if now >= (bot._laneSwitchGoLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._laneSwitchGoLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s lane-switch-go tower=%s towerHp=%s lane=%d from=%s by=%s age=%.0f seen=%d dist=%d",
				now,
				ShortHeroName(bot),
				(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				seen and tostring(tower:GetHealth()) or "-",
				lane,
				tostring(record.from or "-"),
				tostring(record.by or "-"),
				now - record.at,
				seen and 1 or 0,
				math.floor(GetUnitToUnitDistance(bot, tower))
			)
		)
	end
	return true
end
-- The team's push lane from a fresh switch whose T3 stands (LaneSwitchRules.TeamLane; headless game 291 t=2566: the
-- lane pick by the lane fronts took another lane at age 20, `push-gate lane=2 why=not-team-lane / lock-other-lane`), or
-- nil. Line (once per record per team, the first time it sets the team's lane): [SHy-PUSH] team-lane-follow lane=
-- by= age= tower=
Push.teamLaneFollowLogged = {}
function Push.LaneSwitchTeamLane()
	local record = Push.LaneSwitchRecord()
	local now = DotaTime()
	if record == nil or not Push.LaneSwitchRules.Fresh(record, now) then
		return nil
	end
	return Push.LaneSwitchRules.TeamLane(record, now, Push.IsBuildingStanding(record.target))
end
function Push.LogTeamLaneFollow(lane)
	local record = Push.LaneSwitchRecord()
	local team = GetTeam()
	if record == nil or Push.teamLaneFollowLogged[team] == record.at then
		return
	end
	Push.teamLaneFollowLogged[team] = record.at
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s team-lane-follow lane=%s by=%s age=%.0f tower=%s",
			DotaTime(),
			team == TEAM_DIRE and "dire" or "radiant",
			tostring(lane),
			tostring(record.by or "-"),
			DotaTime() - (record.at or DotaTime()),
			record.target ~= nil and (string.gsub(record.target:GetUnitName(), "npc_dota_", "")) or "-"
		)
	)
end
-- Does a push lock on lane `locked` give way to the team's fresh switch (headless game 291 t=2566: `push-gate lane=2
-- why=lock-other-lane` at age 20)? Yes while the switch's lane is the team's push lane (teamLane) and the lock is on
-- another one. Line (once per record per team): [SHy-PUSH] lock-follow lane= was= by=
-- The hg-many hold (hg_many.lua) capped this team's push on a lane: stamped by the gate's cap, read by
-- Push.HgManyFreesLane. [team][lane] = DotaTime().
Push.hgManyHeldAt = {}
function Push.NoteHgManyHold(team, lane)
	Push.hgManyHeldAt[team] = Push.hgManyHeldAt[team] or {}
	Push.hgManyHeldAt[team][lane] = DotaTime()
end
-- heldLane (the team's lane or the lock) is capped by the hg-many hold and hg-many lets `lane` go, so heldLane does not
-- gate it (LaneSwitchRules.HgManyFrees). HgMany.Allows is asked only with a fresh hold. gate: "team" | "lock", for the
-- line [SHy-PUSH] hg-many-free gate= held= lane= (once per 5 s per team and gate).
function Push.HgManyFreesLane(team, heldLane, lane, gate)
	if heldLane == lane then
		return false
	end
	local held = Push.hgManyHeldAt[team]
	local heldAt = held ~= nil and held[heldLane] or nil
	local now = DotaTime()
	if heldAt == nil or now - heldAt > Push.LaneSwitchRules.HG_MANY_HELD_FRESH then
		return false
	end
	local frees = Push.LaneSwitchRules.HgManyFrees({
		heldAt = heldAt,
		now = now,
		otherAllowed = HgMany.Allows(team, lane, "gate"),
	})
	if frees then
		Push.hgManyFreeLogAt = Push.hgManyFreeLogAt or {}
		local key = team .. gate
		if now - (Push.hgManyFreeLogAt[key] or -999) >= 5 then
			Push.hgManyFreeLogAt[key] = now
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s hg-many-free gate=%s held=%d lane=%d",
					now,
					team == TEAM_RADIANT and "radiant" or "dire",
					gate,
					heldLane,
					lane
				)
			)
		end
	end
	return frees
end
function Push.LockFollowSwitch(bot, locked, teamLane)
	local switchLane = Push.LaneSwitchTeamLane()
	if switchLane == nil or teamLane ~= switchLane or locked == switchLane then
		return false
	end
	local record = Push.LaneSwitchRecord()
	local team = GetTeam()
	Push.lockFollowLogged = Push.lockFollowLogged or {}
	if record ~= nil and Push.lockFollowLogged[team] ~= record.at then
		Push.lockFollowLogged[team] = record.at
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s lock-follow lane=%d was=%s by=%s",
				DotaTime(),
				team == TEAM_DIRE and "dire" or "radiant",
				switchLane,
				tostring(locked),
				ShortHeroName(bot)
			)
		)
	end
	return true
end
-- Does the team's fresh switch keep this bot at `tower`, its T3, over the team's step-out note (why=group-step-out),
-- the walk to our lane front (why=front-walk) and the tower-deflect walk-out (why=deflect)? LaneSwitchRules.GoHolds,
-- with this bot's tower damage check read now on a seen T3 (Push.LaneSwitchTowerDamage: the heroes at it bring it down
-- before its hits, shared over them, take TOWER_NO_CREEP_HP_SHARE of this bot's HP). Read once per frame per bot.
-- Line (once per 3s per bot and why, and on a change of the answer at most once a second): [SHy-PUSH]
-- lane-switch-yield why=deflect|group-step-out|front-walk|gather ok=0|1 reason= tower= towerHp= lane= age= taken=
-- share= heroes= groupDps= hp= dist= (heroes= / groupDps=: the heroes the damage check counted near this bot, -: the
-- T3 unseen, the switch's answer kept)
function Push.LaneSwitchGoHolds(bot, lane, tower, why)
	local record = Push.LaneSwitchRecord()
	local now = DotaTime()
	if
		record == nil
		or tower == nil
		or record.target ~= tower
		or not Push.LaneSwitchRules.Fresh(record, now)
		or not Push.IsBuildingStanding(tower)
		or not Push.LaneSwitchRules.GoNear(GetUnitToUnitDistance(bot, tower))
	then
		return false
	end
	local read = bot._laneSwitchGoRead
	if read == nil or read.at ~= now or read.tower ~= tower or read.lane ~= lane then
		local seen = tower:CanBeSeen() == true
		local damageOk, damage = nil, nil
		if seen then
			damageOk, damage = Push.LaneSwitchTowerDamage(bot, tower)
		end
		local ok, reason = Push.LaneSwitchRules.GoHolds({
			record = record,
			now = now,
			lane = lane,
			isTarget = true,
			seen = seen,
			protected = seen and Push.HasBackdoorProtect(tower),
			damageOk = damageOk,
		})
		read = { at = now, tower = tower, lane = lane, ok = ok, reason = reason, damage = damage }
		bot._laneSwitchGoRead = read
	end
	bot._laneSwitchYieldLog = bot._laneSwitchYieldLog or {}
	local log = bot._laneSwitchYieldLog[why]
	if (log == nil or (log.ok ~= read.ok and now >= log.at + 1) or now >= log.at + 3) and not Fu.IsMeepoClone(bot) then
		bot._laneSwitchYieldLog[why] = { at = now, ok = read.ok }
		local damage = read.damage
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s lane-switch-yield why=%s ok=%d reason=%s tower=%s towerHp=%s lane=%s age=%.0f taken=%s share=%s heroes=%s groupDps=%s hp=%.2f dist=%d",
				now,
				ShortHeroName(bot),
				tostring(why),
				read.ok and 1 or 0,
				tostring(read.reason),
				(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				-- An unseen tower's GetHealth is a placeholder (headless game 299: towerHp=666).
				tower:CanBeSeen() and tostring(tower:GetHealth()) or "-",
				tostring(lane),
				now - record.at,
				damage ~= nil and damage.taken ~= nil and tostring(math.floor(damage.taken)) or "-",
				damage ~= nil and tostring(math.floor((damage.hpShare or 0) * (damage.health or 0))) or "-",
				damage ~= nil and tostring(damage.heroes or 0) or "-",
				damage ~= nil and tostring(math.floor(damage.groupDps or 0)) or "-",
				Fu.GetHP(bot),
				math.floor(GetUnitToUnitDistance(bot, tower))
			)
		)
	end
	return read.ok
end
-- The push's creep-wave wait asks (Push.GatherAct "front", PushRules.GatherAct switchGo): is this bot in a push on the
-- team's fresh switch lane, within FRONT_HOLD_RANGE of its T3, and does the switch's go keep it there
-- (Push.LaneSwitchGoHolds why=gather)?
function Push.GatherSwitchGo(bot)
	local record = Push.LaneSwitchRecord()
	if record == nil or record.target == nil or not Fu.IsPushing(bot) then
		return false
	end
	local lane = Fu.GetModeLane(bot:GetActiveMode())
	if lane == nil or lane ~= record.lane or not Push.IsBuildingStanding(record.target) then
		return false
	end
	if GetUnitToUnitDistance(bot, record.target) > PushRules.FRONT_HOLD_RANGE then
		return false
	end
	return Push.LaneSwitchGoHolds(bot, lane, record.target, "gather")
end
-- The item think asks (ability_item_usage_generic.lua Usage.DeflectSwitchYield): does this bot's no-creep
-- tower-deflect walk-out yield to the team's fresh switch at `tower` (Push.LaneSwitchGoHolds why=deflect)? Only in a
-- push mode on the switch's lane. The deflect's own escape yields (retreat, channel, under 40% HP) come first, and the
-- push's own step-out (under 60% HP, or 5 s of tower hits over 40% of its HP) still walks it out.
function Push.LaneSwitchDeflectYield(bot, tower)
	if not Fu.IsPushing(bot) then
		return false
	end
	local lane = Fu.GetModeLane(bot:GetActiveMode())
	if lane == nil then
		return false
	end
	return Push.LaneSwitchGoHolds(bot, lane, tower, "deflect")
end
-- A bot held at a tower on lane `from` picked the switch to lane `to`'s T3 (Push.NoCreepLeaveHighGround). The record
-- is written when the held tower is on the window's or the strength push's lane and no fresh switch holds
-- (LaneSwitchRules.Note). A new record moves a running window to it at once, and the strength push with it. Lines:
-- [SHy-PUSH] team-lane-switch lane= from= window= strength= tower= by= (per new record), window-lane why=switch (the window
-- moved; the fields of WindowLane's line), lane-switch-skip why=not-team|not-neighbour (once per 5s per bot),
-- window-lane-skip why=not-neighbour (a window on top or bot does not move to the other one, #614 decision).
function Push.NoteLaneSwitch(bot, from, to, t3)
	local team = GetTeam()
	local now = DotaTime()
	local adv = advantageByTeam[team]
	local windowLane = adv ~= nil and Push.AdvantageActive(team) and adv.lane or nil
	local okStrength, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	local strength = nil
	if okStrength and type(StrengthPush) == "table" and StrengthPush.State ~= nil then
		strength = StrengthPush.State(team)
	end
	local strengthLane = strength ~= nil and strength.active and strength.lane or nil
	local current = Push.LaneSwitchRecord()
	local record, why = Push.LaneSwitchRules.Note(current, {
		now = now,
		from = from,
		to = to,
		windowLane = windowLane,
		strengthLane = strengthLane,
		standing = current ~= nil and Push.IsBuildingStanding(current.target),
	})
	if why == "not-team" or why == "not-neighbour" then
		if now >= (bot._laneSwitchSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._laneSwitchSkipLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s lane-switch-skip why=%s lane=%d from=%d window=%s strength=%s",
					now,
					ShortHeroName(bot),
					why,
					to,
					from,
					tostring(windowLane or "-"),
					tostring(strengthLane or "-")
				)
			)
		end
		return
	end
	if why ~= "new" then
		return
	end
	record.target, record.by = t3, ShortHeroName(bot)
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	Fu.Utils.GameStates.pushLaneSwitch = Fu.Utils.GameStates.pushLaneSwitch or {}
	Fu.Utils.GameStates.pushLaneSwitch[team] = record
	local teamName = team == TEAM_DIRE and "dire" or "radiant"
	local towerName = (string.gsub(t3:GetUnitName(), "npc_dota_", ""))
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s team-lane-switch lane=%d from=%d window=%s strength=%s tower=%s by=%s",
			now,
			teamName,
			to,
			from,
			tostring(windowLane or "-"),
			tostring(strengthLane or "-"),
			towerName,
			record.by
		)
	)
	-- A window on a lane not next to the switch's (top and bot, #614 decision) stays where it is.
	if windowLane ~= nil and windowLane ~= to and not Push.LaneSwitchRules.IsNeighbour(windowLane, to) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-lane-skip why=not-neighbour lane=%s was=%s window=%s target=%s from=%s",
				now,
				teamName,
				tostring(to),
				tostring(windowLane),
				tostring(adv.why),
				towerName,
				record.by
			)
		)
	elseif windowLane ~= nil and windowLane ~= to then
		adv.lane, adv.laneTarget, adv.baseFirstTarget = to, t3, nil
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-lane lane=%s why=switch was=%s window=%s target=%s from=%s",
				now,
				teamName,
				tostring(to),
				tostring(windowLane),
				tostring(adv.why),
				towerName,
				record.by
			)
		)
	end
	if strength ~= nil and StrengthPush.FollowLaneSwitch ~= nil then
		StrengthPush.FollowLaneSwitch(strength, team, now)
	end
end
-- The tower holds' shared out / hold band and the creep skip while a bot is held out of a tower (PR #327, game 242;
-- bots/lib/systems/tower_hold_rules.lua). bot._towerHoldBand: { tower, act, since, lastAt }, written by the no-creep hold
-- and the hold after a step-out, so a bot passing from one to the other keeps its act.
Push.TowerHoldRules = require(GetScriptDirectory() .. "/lib/systems/tower_hold_rules")
-- This think's act at this tower ("out" | "hold"), the turn (TowerHoldRules.Band) and, when the act changed this
-- think, how long the previous one lasted (nil: no change, or no previous act).
function Push.TowerHoldBand(bot, tower, reach, dist)
	local now = DotaTime()
	local band = bot._towerHoldBand
	if band ~= nil and (band.tower ~= tower or now - band.lastAt > Push.TowerHoldRules.HOLD_FRESH) then
		band = nil
	end
	local act, turn = Push.TowerHoldRules.Band({
		dist = dist,
		reach = reach,
		prev = band ~= nil and band.act or nil,
		prevAge = band ~= nil and now - band.since or nil,
	})
	local changedAge = nil
	if band == nil or band.act ~= act then
		changedAge = band ~= nil and now - band.since or nil
		band = { tower = tower, act = act, since = now }
		bot._towerHoldBand = band
	end
	band.lastAt = now
	return act, turn, changedAge
end
-- Too far from the tower for the no-creep hold (TowerHoldRules.TooFar, game 244 fix). held: this bot's out / hold band
-- ran at this tower within TowerHoldRules.HOLD_FRESH (Push.TowerHoldBand). Returns tooFar, farBy.
function Push.NoCreepHoldTooFar(bot, tower, reach, dist)
	local band = bot._towerHoldBand
	local held = band ~= nil
		and band.tower == tower
		and DotaTime() - (band.lastAt or -math.huge) <= Push.TowerHoldRules.HOLD_FRESH
	return Push.TowerHoldRules.TooFar({ dist = dist, reach = reach, held = held })
end
-- The tower this bot is held out of on this lane (TowerHoldRules.HeldWhy: its own step-out, the team's, or a tower hold
-- that ran in the last second), with why; nil once our wave is at that tower. Once per think per bot.
function Push.HeldOutTower(bot, lane)
	local now = DotaTime()
	local cached = bot._heldOutTower
	if cached ~= nil and cached.at == now and cached.lane == lane then
		return cached.tower, cached.why
	end
	local own = bot._stepOutFrontHold
	local ownOk = own ~= nil and own.lane == lane and Push.IsBuildingStanding(own.tower)
	local group = Push.stepOutFrontByTeam[GetTeam()]
	local groupOk = group ~= nil and group.lane == lane and Push.IsBuildingStanding(group.tower)
	-- The team's step-out note yields to the fresh switch's go at that T3 (headless game 291 t=2550-2564:
	-- `hit-unit-skip why=group-step-out` on Bloodseeker and Necrophos after Puck and Earthshaker stepped out on their HP).
	if groupOk and Push.LaneSwitchGoHolds(bot, lane, group.tower, "group-step-out") then
		groupOk = false
	end
	local band = bot._towerHoldBand
	local bandOk = band ~= nil and Push.IsBuildingStanding(band.tower)
	local why = Push.TowerHoldRules.HeldWhy({
		ownSince = ownOk and now - own.at or nil,
		groupSince = groupOk and now - group.at or nil,
		groupTowerDist = groupOk and GetUnitToUnitDistance(bot, group.tower) or nil,
		holdSince = bandOk and now - band.lastAt or nil,
		holdSeconds = PushRules.FRONT_HOLD_SECONDS,
		holdRange = PushRules.FRONT_HOLD_RANGE,
	})
	local tower = nil
	if why == "step-out" then
		tower = own.tower
	elseif why == "group-step-out" then
		tower = group.tower
	elseif why == "tower-hold" then
		tower = band.tower
	end
	if tower ~= nil then
		local front = GetLaneFrontLocation(GetTeam(), lane, 0)
		if front ~= nil and Push.TowerHoldRules.WaveAtTower(GetUnitToLocationDistance(tower, front)) then
			tower, why = nil, nil
		end
	end
	bot._heldOutTower = { at = now, lane = lane, tower = tower, why = why }
	return tower, why
end
-- The push's creep pick skips a creep under the tower this bot is held out of (TowerHoldRules.CreepUnderTower; #324
-- item 14, game 242 t=763-764: Earthshaker and Shadow Demon walked from 856 to 597 of the Radiant mid T1 on
-- `step=hit-unit` toward a melee creep next to it, 3 s after the team's step-out there). True: skip this unit.
-- Line (once per 3s per bot): [SHy-PUSH] hit-unit-skip why=step-out|group-step-out|tower-hold tower= creep= creepDist=
-- reach= dist= hp=
function Push.StepOutCreepSkip(bot, lane, unit)
	local tower, why = Push.HeldOutTower(bot, lane)
	if tower == nil then
		return false
	end
	local reach = TowerReach(bot, tower)
	local creepDist = GetUnitToUnitDistance(unit, tower)
	if not Push.TowerHoldRules.CreepUnderTower(creepDist, reach) then
		return false
	end
	local now = DotaTime()
	if now >= (bot._heldCreepSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._heldCreepSkipLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s hit-unit-skip why=%s tower=%s creep=%s creepDist=%d reach=%d dist=%d hp=%.2f",
				now,
				ShortHeroName(bot),
				why,
				(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				(string.gsub(unit:GetUnitName(), "npc_dota_", "")),
				math.floor(creepDist),
				math.floor(reach),
				math.floor(GetUnitToUnitDistance(bot, tower)),
				Fu.GetHP(bot)
			)
		)
	end
	return true
end
-- No walk back to the lane front right after a step-out or in a window at its target (#324, game 110 27:02-27:34, 17:16,
-- 18:14; PushRules.FrontWalkHold). PushThink asks it only when its walk would run (2000+ from the front). No hero hit in
-- 3s, else nil (the walk's own rule decides). Returns:
--   "push"  this bot holds a finish on a tower of this lane within 2000 (FinishTower arms it with 2 of ours, so a pair
--           in a window does not walk away from the tower it is finishing), or a window runs on this lane with 3+ of
--           ours near and its target within 2000, or the team's fresh lane switch keeps this bot at its T3
--           (Push.LaneSwitchGoHolds why=front-walk, headless game 291): no walk, the push goes on there;
--   "held"  why=switch-walk act=walk: farther than 2000 from the fresh switch's T3, the bot walks to it, not to our
--           lane front (headless game 299); act=gather: within 2000 with too few of ours there yet, it waits at the
--           same spot out of the T3's reach instead of walking back to our lane front (PR #327 item 61, game 318);
--   "held"  within FRONT_HOLD_SECONDS of this bot's step-out (or the team's, at a tower within 2000): it walks to its own
--           step-out point, steps out of the tower's reach (Push.StepOutPick; out or hold by the band it shares with the
--           no-creep hold, Push.TowerHoldBand), hits a lane creep outside the reach + HELD_TOWER_MARGIN, or stands; the
--           tower falling, the wave coming back (front under 2000) or the seconds running out end it;
--   nil     the walk runs.
-- Line (on a change of why or act, at most once a second, else once per 3s per bot): [SHy-PUSH] front-hold
-- why=finish|window|switch|switch-walk|step-out|group-step-out act=push|walk|gather|to-point|out|creep|hold lane= front=
-- since= tower= towerDist=
-- allies= hp= reach= others=<other heroes still at the hold's tower>|-;
-- why=group-back act=walk lane= front= tower= towerDist= allies=<others still at the push> hp= (live game 188:
-- the group fell back, this bot walks with it instead of back to the tower alone).
function Push.FrontWalkHoldThink(bot, lane, distanceToFront)
	if bot:WasRecentlyDamagedByAnyHero(3) then
		return nil
	end
	local now = DotaTime()
	local botLoc = bot:GetLocation()
	local windowOnLane, _, windowTarget = Push.AdvantageWindowOnLane(lane)
	local own = bot._stepOutFrontHold
	if own ~= nil and (own.lane ~= lane or not Push.IsBuildingStanding(own.tower)) then
		own = nil
	end
	local group = Push.stepOutFrontByTeam[GetTeam()]
	if group ~= nil and (group.lane ~= lane or not Push.IsBuildingStanding(group.tower)) then
		group = nil
	end
	-- The team's fresh switch at its T3 on this lane (PushRules.FrontWalkHold switchGo; headless game 291): no walk to
	-- our lane front, and the team's step-out note at that T3 does not hold this bot.
	local switchRecord = Push.LaneSwitchRecord()
	local switchTower = switchRecord ~= nil and switchRecord.lane == lane and switchRecord.target or nil
	local switchGo = switchTower ~= nil and Push.LaneSwitchGoHolds(bot, lane, switchTower, "front-walk")
	if switchGo and group ~= nil and group.tower == switchTower then
		group = nil
	end
	local alliesNear = #(Fu.GetAlliesNearLoc(botLoc, 1600) or {})
	local finishHold = bot._finishHold
	local finishOn = finishHold ~= nil
		and finishHold.lane == lane
		and Push.IsBuildingStanding(finishHold.tower)
		and GetUnitToUnitDistance(bot, finishHold.tower) <= PushRules.FRONT_HOLD_RANGE
	-- Live game 188 31:47: the other heroes that stay with the push at the hold's tower (PushRules.FRONT_HOLD_GROUP_*).
	local holdTower = windowOnLane and windowTarget or nil
	if holdTower == nil and own ~= nil then
		holdTower = own.tower
	elseif holdTower == nil and switchGo then
		holdTower = switchTower
	elseif holdTower == nil and group ~= nil then
		holdTower = group.tower
	end
	local othersNear = nil
	if holdTower ~= nil and Push.IsBuildingStanding(holdTower) then
		othersNear = 0
		for _, ally in ipairs(Fu.GetAlliesNearLoc(holdTower:GetLocation(), PushRules.FRONT_HOLD_RANGE) or {}) do
			if
				ally ~= bot
				and (
					GetUnitToUnitDistance(ally, bot) <= PushRules.FRONT_HOLD_GROUP_RADIUS
					or GetUnitToUnitDistance(ally, holdTower) <= PushRules.FRONT_HOLD_GROUP_RADIUS
				)
			then
				othersNear = othersNear + 1
			end
		end
	end
	local why = PushRules.FrontWalkHold({
		othersNear = othersNear,
		finish = finishOn,
		window = windowOnLane,
		windowTargetDist = windowTarget ~= nil and GetUnitToUnitDistance(bot, windowTarget) or nil,
		alliesNear = alliesNear,
		ownSince = own ~= nil and now - own.at or nil,
		groupSince = group ~= nil and now - group.at or nil,
		groupTowerDist = group ~= nil and GetUnitToUnitDistance(bot, group.tower) or nil,
		switchGo = switchGo,
		switchTargetDist = switchGo and GetUnitToUnitDistance(bot, switchTower) or nil,
	})
	if why == nil then
		return nil
	end
	if why == "group-back" then
		-- The group fell back to wait for our wave: this bot follows (the walk to our lane front runs).
		local log = bot._frontHoldLog
		if (log == nil or log.why ~= why or now >= log.at + 3) and not Fu.IsMeepoClone(bot) then
			bot._frontHoldLog = { at = now, why = why }
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s front-hold why=group-back act=walk lane=%s front=%d tower=%s towerDist=%d allies=%d hp=%.2f",
					now,
					ShortHeroName(bot),
					tostring(lane),
					math.floor(distanceToFront),
					(string.gsub(holdTower:GetUnitName(), "npc_dota_", "")),
					math.floor(GetUnitToUnitDistance(bot, holdTower)),
					othersNear or -1,
					Fu.GetHP(bot)
				)
			)
		end
		return nil
	end
	local result, act, tower, since = "push", "push", windowTarget, nil
	if why == "finish" then
		tower = finishHold.tower
	elseif why == "switch" then
		tower = switchTower
	elseif why == "switch-walk" then
		-- The walk to the switch's T3 (headless game 299): the spot the switch itself walks to, out of its reach + 200
		-- toward our fountain; within FRONT_HOLD_RANGE the push takes it ("switch"). Within that range with too few of
		-- ours there yet (PR #327 item 61, headless game 318: "group-back" there walked them to our lane front), the bot
		-- waits at the same spot for the rest: act=gather.
		result, act, tower = "held", "walk", switchTower
		if GetUnitToUnitDistance(bot, switchTower) <= PushRules.FRONT_HOLD_RANGE then
			act = "gather"
		end
		-- The spot is now stood on, so its reach is floored at the tier's attack range from game_values.lua (Tower[3]
		-- AttackRange 700): an unseen T3 read reach=368 in headless game 318, which would put the spot inside its range.
		local spotReach = TowerReach(bot, switchTower)
		local values = Push.WindowGameValues()
		local tier = tonumber(string.match(switchTower:GetUnitName(), "_tower(%d)"))
		local towerValues = values and values.Tower ~= nil and tier ~= nil and values.Tower[tier] or nil
		if towerValues ~= nil and towerValues.AttackRange ~= nil then
			spotReach =
				math.max(spotReach, towerValues.AttackRange + switchTower:GetBoundingRadius() + bot:GetBoundingRadius())
		end
		bot:Action_MoveToLocation(
			Fu.AdjustLocationWithOffsetTowardsFountain(
				switchTower:GetLocation(),
				spotReach + PushRules.STEP_OUT_PAST_REACH
			)
		)
	elseif why ~= "window" then
		result = "held"
		local note = why == "step-out" and own or group
		tower, since = note.tower, now - note.at
		local reach = TowerReach(bot, tower)
		local towerDist = GetUnitToUnitDistance(bot, tower)
		local point = why == "step-out" and Vector(own.x, own.y, botLoc.z) or nil
		if point ~= nil and GetUnitToLocationDistance(bot, point) > 150 then
			act = "to-point"
			bot:Action_MoveToLocation(point)
		elseif Push.TowerHoldBand(bot, tower, reach, towerDist) == "out" then
			-- Out or hold by the band shared with the no-creep hold (game 242 fix, Push.TowerHoldBand).
			act = "out"
			local outTo = reach + Push.TowerHoldRules.BAND_TO
			local x, y = Push.StepOutPick(bot, tower, outTo, lane)
			if x ~= nil then
				bot:Action_MoveToLocation(Vector(x, y, botLoc.z))
			else
				bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), outTo))
			end
		else
			-- A creep outside the reach + HELD_TOWER_MARGIN, as the push's creep pick (Push.StepOutCreepSkip).
			local creepTarget = nil
			for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(bot:GetAttackRange() + 100, 1600), true) or {}) do
				if
					Fu.IsValid(creep)
					and Fu.CanBeAttacked(creep)
					and not Push.TowerHoldRules.CreepUnderTower(GetUnitToUnitDistance(creep, tower), reach)
				then
					creepTarget = creep
					break
				end
			end
			if creepTarget ~= nil then
				act = "creep"
				bot:Action_AttackUnit(creepTarget, true)
			else
				act = "hold"
				bot:Action_MoveToLocation(botLoc)
			end
		end
	end
	local log = bot._frontHoldLog
	-- A change of act prints too, at most once a second (game 242 fix: the act after a step-out is read on the next line).
	-- A change of why the same (PR #327 item 61: "window" and "switch-walk" may alternate as the others arrive).
	if
		(log == nil or ((log.why ~= why or log.act ~= act) and now >= log.at + 1) or now >= log.at + 3)
		and not Fu.IsMeepoClone(bot)
	then
		bot._frontHoldLog = { at = now, why = why, act = act }
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s front-hold why=%s act=%s lane=%s front=%d since=%s tower=%s towerDist=%d allies=%d hp=%.2f reach=%d others=%s",
				now,
				ShortHeroName(bot),
				why,
				act,
				tostring(lane),
				math.floor(distanceToFront),
				since ~= nil and string.format("%.1f", since) or "-",
				tower ~= nil and (string.gsub(tower:GetUnitName(), "npc_dota_", "")) or "-",
				tower ~= nil and math.floor(GetUnitToUnitDistance(bot, tower)) or -1,
				alliesNear,
				Fu.GetHP(bot),
				tower ~= nil and math.floor(TowerReach(bot, tower)) or -1,
				othersNear ~= nil and tostring(othersNear) or "-"
			)
		)
	end
	return result
end
-- Hit the push's T4 directly while no enemy hero is near and it is within the bot's attack range + 300
-- (PushRules.T4DirectHit; #12 items 86 / 93, game 102 t=1803-1812 and t=1745: at the T4 with no enemy alive the steps
-- went hit-unit, approach-target, tower-step-out and gather-act in turn, `[SHy-STUCK] path=1292 moved=121`). The T4 is
-- the push lock's target on this lane, or the window's T4 (Push.WindowT4). Not while the T4 shoots this bot: the tower
-- step-out below decides then. Recorded as the step "t4-direct" (Push.NoteStep), so the step hold keeps it.
-- Line (once per 5s per bot): [SHy-PUSH] t4-direct-hit lane= tower= dist= range= hp= was=.
function Push.T4DirectHitThink(bot, lane)
	local lock = (targetLocks[bot:GetPlayerID()] or {})[lane]
	local t4 = lock ~= nil and lock.target or nil
	-- Not the lock's T4 when #615's T4 rule refuses it (Push.PickT4Refused; game 335 t=2891: three t4-direct-hit
	-- why=target from a t4-only pick); the window's own T4 keeps its gate.
	local windowT4 = Push.WindowT4(lane)
	if
		not (Push.IsBuildingStanding(t4) and PushRules.IsT4Name(t4:GetUnitName()))
		or Push.PickT4Refused(t4, bot, windowT4)
	then
		t4 = windowT4
	end
	-- A low T4 in reach (PushRules.LowInReach, game 106 fix A.2: Dire's T4 at 409 HP stood 34:00-37:21 with Sniper 346
	-- from it): the lock's or window's T4, else the nearest enemy tower when it is a T4; then no window or ally needed.
	local function LowT4(tower)
		return Fu.IsValidBuilding(tower)
			and tower:IsAlive()
			and PushRules.IsT4Name(tower:GetUnitName())
			and PushRules.LowInReach({
				attackable = Fu.CanBeAttacked(tower) and not Push.HasBackdoorProtect(tower),
				hpRatio = tower:GetHealth() / math.max(1, tower:GetMaxHealth()),
				distance = GetUnitToUnitDistance(bot, tower),
				enemiesNear = #(Fu.GetEnemiesNearLoc(tower:GetLocation(), 1200) or {}),
				alliesNear = (Push.TowerHitters(tower)),
			})
	end
	local lowInReach = false
	if t4 == nil or not Push.IsBuildingStanding(t4) then
		local tower = (bot:GetNearbyTowers(PushRules.LOW_IN_REACH_RANGE, true) or {})[1]
		lowInReach = LowT4(tower) == true
		t4 = lowInReach and tower or nil
	else
		lowInReach = LowT4(t4) == true
	end
	if t4 == nil or not Push.IsBuildingStanding(t4) then
		return false
	end
	local distance = GetUnitToUnitDistance(bot, t4)
	local attackRange = bot:GetAttackRange()
	local hp = Fu.GetHP(bot)
	local enemiesAlive = 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			enemiesAlive = enemiesAlive + 1
		end
	end
	local alliesNear = 0
	for _, ally in pairs(bot:GetNearbyHeroes(1600, false, BotMode.None) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			alliesNear = alliesNear + 1
		end
	end
	local hit = PushRules.T4DirectHit({
		window = Push.AdvantageActive(GetTeam()) or enemiesAlive == 0,
		lowInReach = lowInReach,
		alliesNear = alliesNear,
		gatherWait = Push.GatherWaitHolding(bot),
		enemiesNear = #(bot:GetNearbyHeroes(1600, true, BotMode.None) or {}),
		isT4 = PushRules.IsT4Name(t4:GetUnitName()),
		attackable = Fu.CanBeAttacked(t4) and not Push.HasBackdoorProtect(t4) and not t4:HasModifier(GLYPH_MODIFIER),
		distance = distance,
		attackRange = attackRange,
		-- The tower step-out's window (PushThink: hit by a tower in the last 2-4s under 60% HP).
		towerOnMe = t4:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(hp < 0.6 and 4 or 1),
		hp = hp,
		creepHit = bot:WasRecentlyDamagedByCreep(1),
	})
	if not hit then
		return false
	end
	local was = bot._stepHoldPrev ~= nil and bot._stepHoldPrev.kind or "-"
	bot:Action_AttackUnit(t4, true)
	Push.NoteStep(bot, lane, "t4-direct", "attack", t4, nil)
	if was ~= "t4-direct" and DotaTime() >= (bot._t4DirectLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._t4DirectLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s t4-direct-hit lane=%s tower=%s dist=%d range=%d hp=%.2f was=%s why=%s",
				DotaTime(),
				ShortHeroName(bot),
				tostring(lane),
				(string.gsub(t4:GetUnitName(), "npc_dota_", "")),
				math.floor(distance),
				math.floor(attackRange),
				Fu.GetHP(bot),
				was,
				lowInReach and "low-in-reach" or "target"
			)
		)
	end
	return true
end
-- The push's last order by the step that gave it, for the end of the [SHy-STUCK] line (#12 game 245: 5 of the 15 STUCK
-- lines near a gather-act stood by a why=block-hold, and the line did not name the order that moved the bot). src: the
-- step (Push.NoteStep), gather:<why> (Push.GatherAct), alone-join, to-front, tower-step-out. since: when it took over
-- from the source before it (was). No decision reads it. Printed by Usage.PushOrderText
-- (ability_item_usage_generic.lua).
function Push.NoteOrder(bot, src)
	local now = DotaTime()
	local last = bot._pushOrder
	if last ~= nil and last.src == src then
		last.at = now
		return
	end
	bot._pushOrder = { src = src, at = now, since = now, was = last ~= nil and last.src or nil }
end
function Push.NoteStep(bot, lane, kind, order, unit, location, reach)
	Push.NoteOrder(bot, kind)
	local now = DotaTime()
	local prev = bot._stepHoldPrev
	local lock = (targetLocks[bot:GetPlayerID()] or {})[lane]
	bot._stepHold = {
		lane = lane,
		kind = kind,
		order = order,
		unit = unit,
		location = location,
		reach = reach,
		start = now,
		lastAt = now,
		hp = Fu.GetHP(bot),
		target = lock ~= nil and lock.target or nil,
		holds = 0,
	}
	if
		prev ~= nil
		and prev.kind ~= kind
		and now - prev.at < 4
		and now >= (bot._stepHoldLogAt or -999)
		and not Fu.IsMeepoClone(bot)
		and #(bot:GetNearbyTowers(1600, true) or {}) > 0
	then
		bot._stepHoldLogAt = now + 4
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s push-step-hold lane=%s step=%s was=%s after=%.1f prevEnd=%s prevHolds=%d hp=%.2f",
				now,
				ShortHeroName(bot),
				tostring(lane),
				kind,
				prev.kind,
				now - prev.at,
				tostring(prev.endWhy or "-"),
				prev.holds or 0,
				Fu.GetHP(bot)
			)
		)
	end
	bot._stepHoldPrev = { kind = kind, at = now }
end
-- Returns true when it ordered the held step again this think.
function Push.StepHoldThink(bot, lane)
	local held = bot._stepHold
	if held == nil then
		return false
	end
	local now = DotaTime()
	local function release(why)
		bot._stepHold = nil
		local prev = bot._stepHoldPrev
		if prev ~= nil then
			prev.endWhy, prev.holds = why, held.holds
		end
		return false
	end
	-- Another lane, or a think in between that did not come here (an earlier branch of PushThink or another mode).
	if held.lane ~= lane or now - held.lastAt > 0.5 then
		return release("gap")
	end
	if Push.GatherWaitHolding(bot) then
		return release("gather")
	end
	local unitOk = nil
	if held.unit ~= nil then
		-- A building that turned backdoor-protected (our creeps left) is no target either, as in the steps below.
		unitOk = Fu.IsValid(held.unit) and Fu.CanBeAttacked(held.unit) and not Push.HasBackdoorProtect(held.unit)
	end
	local reached = false
	if held.order == "move" then
		if held.unit ~= nil then
			reached = unitOk == true and GetUnitToUnitDistance(bot, held.unit) <= bot:GetAttackRange() + 150
		elseif held.location ~= nil then
			reached = GetUnitToLocationDistance(bot, held.location) <= (held.reach or 150)
		end
	end
	local keep, why = PushRules.StepHold({
		age = now - held.start,
		heroNear = #(bot:GetNearbyHeroes(1200, true, BotMode.None) or {}) > 0,
		hit = bot:WasRecentlyDamagedByAnyHero(1) or bot:WasRecentlyDamagedByTower(1),
		hpDrop = held.hp - Fu.GetHP(bot),
		targetGone = held.target ~= nil and not Push.IsBuildingStanding(held.target),
		unitOk = unitOk,
		reached = reached,
		creepHit = bot:WasRecentlyDamagedByCreep(1),
		order = held.order,
	})
	if not keep then
		return release(why)
	end
	held.lastAt, held.holds = now, held.holds + 1
	Push.NoteOrder(bot, held.kind)
	if held.order == "attack" then
		bot:Action_AttackUnit(held.unit, true)
	elseif held.order == "attack-move" then
		bot:Action_AttackMove(held.location)
	else
		bot:Action_MoveToLocation(held.location)
	end
	return true
end
-- How many of the enemy's six barracks are down (not standing; GetBarracks gives no unit for a destroyed one). For the
-- base close-out (PushRules.CloseOutHolds, #87 game 244 decision). Standing is Push.IsBuildingStanding (a unit, alive),
-- not Utils.IsValidBuilding: that one also needs sight and no invulnerability, and a barracks is invulnerable until its
-- lane's tier 3 falls, so a standing barracks would read as down.
function Push.EnemyBarracksDown()
	local enemy = GetOpposingTeam()
	local down = 0
	for _, id in ipairs({
		Barracks.TopMelee,
		Barracks.TopRanged,
		Barracks.MidMelee,
		Barracks.MidRanged,
		Barracks.BotMelee,
		Barracks.BotRanged,
	}) do
		if not Push.IsBuildingStanding(GetBarracks(enemy, id)) then
			down = down + 1
		end
	end
	return down
end
-- The barracks this bot hits in a window end (#87, the maintainer's decision of 2026-12-29, Q3: "a bot finishes a
-- barracks only if it dies within about 3 s"; game 314 36:40, Bloodseeker at Radiant's bottom barracks): its HP over the
-- attack damage per second (DuelRules.AttackDps, after its armour) of our heroes within RAX_HITTER_RADIUS whose attack
-- target it is (PushRules.RaxFinishFits). Read only while the bot's attack target is a barracks, in the window-end tick
-- (every 0.25 s per bot, within 25 s of a window end). Returns nil (no barracks target) or { fits =, fallIn =, name =,
-- hp =, hitters = }.
Push.RAX_HITTER_RADIUS = 1000
function Push.WindowEndRaxRead(bot)
	local target = bot:GetAttackTarget()
	if target == nil or target:IsNull() or not target:IsAlive() or not isBarracks(target) then
		return nil
	end
	local DuelRules = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	local dps, hitters = 0, 0
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and member:GetAttackTarget() == target
			and GetUnitToUnitDistance(member, target) <= Push.RAX_HITTER_RADIUS
		then
			local memberDps = DuelRules.AttackDps(member, target)
			if memberDps ~= nil then
				dps, hitters = dps + memberDps, hitters + 1
			end
		end
	end
	local hp = target:GetHealth()
	local fits, fallIn = PushRules.RaxFinishFits(hp, dps)
	return { fits = fits, fallIn = fallIn, name = target:GetUnitName(), hp = hp, hitters = hitters }
end
-- The lines of Q3 (2026-12-29), once per window end per bot and kind: [SHy-PUSH] window-end-min-walk held= since= walk=
-- (a stay that waited for the walk's first 3 s, PushRules.WINDOW_END_MIN_WALK; held: the stay's why), window-end-stay
-- why=finishing-rax fallIn= rax= hp= hitters= (a barracks finished), window-end-rax-slow fallIn= rax= hp= hitters= walk=
-- (a barracks that takes longer: the walk home).
function Push.LogWindowEndQ3(bot, state, adv, now, answerWhy, heldBy, changedAt, withdraw, why, raxRead)
	if Fu.IsMeepoClone(bot) then
		return
	end
	if heldBy == "min-walk" and state.loggedMinWalk ~= adv.windowEndAt then
		state.loggedMinWalk = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-min-walk held=%s since=%.1f walk=%s",
				now,
				ShortHeroName(bot),
				tostring(answerWhy),
				now - (changedAt or now),
				tostring(why)
			)
		)
	end
	if raxRead == nil or raxRead.fallIn == nil then
		return
	end
	local kind = (not withdraw and why == "finishing-rax") and "stay" or (withdraw and not raxRead.fits) and "slow"
	if not kind or state["loggedRax-" .. kind] == adv.windowEndAt then
		return
	end
	state["loggedRax-" .. kind] = adv.windowEndAt
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s %s fallIn=%.1f rax=%s hp=%d hitters=%d walk=%s",
			now,
			ShortHeroName(bot),
			kind == "stay" and "window-end-stay why=finishing-rax" or "window-end-rax-slow",
			raxRead.fallIn,
			tostring(raxRead.name),
			math.floor(raxRead.hp or 0),
			raxRead.hitters or 0,
			tostring(why)
		)
	)
end
-- A new window while a walk home runs (#87, the maintainer's decision of 2026-12-29, O2; game 314 t=2207: Bloodseeker's
-- walk from Radiant's bottom barracks was 7 s old when `advantage-start why=dead2 respawnLeft=6` turned him back, and he
-- died there at t=2220): the walk goes on when their first respawn comes before the bot could walk back to where the walk
-- began and finish (PushRules.RespawnBeforeBack). Read only on a window-end tick (0.25 s per bot) whose walk a new window
-- would end: one distance and one move-speed read. respawnLeft: advantage.minLeft, aged by the time since its read (at
-- most 0.5 s old). Returns nil (no walk start or no enemy dead) or { keep =, left =, back =, dist =, speed = }.
function Push.RespawnWalkRead(bot, state, adv, now)
	if state.walkFrom == nil or adv.minLeft == nil then
		return nil
	end
	local left = math.max(0, adv.minLeft - (now - (adv.at or now)))
	local dist = GetUnitToLocationDistance(bot, state.walkFrom)
	local speed = bot:GetCurrentMovementSpeed()
	local keep, back = PushRules.RespawnBeforeBack(left, dist, speed)
	return { keep = keep, left = left, back = back, dist = dist, speed = speed }
end
-- The line of O2 (once per window end per bot, when the walk goes on): [SHy-PUSH] window-end-respawn-walk respawnLeft=
-- back= finish= short= walk= dist= speed= goal=. back: seconds to walk back to where the walk began (dist at speed);
-- finish: PushRules.RAX_FINISH_SECONDS; short: back + finish - respawnLeft (above 0: no time to come back); walk: seconds
-- the walk had run; goal: the walk's own why.
function Push.LogRespawnWalk(bot, state, adv, now, heldBy, changedAt, why, read)
	if
		heldBy ~= "respawn-walk"
		or read == nil
		or state.loggedRespawnWalk == adv.windowEndAt
		or Fu.IsMeepoClone(bot)
	then
		return
	end
	state.loggedRespawnWalk = adv.windowEndAt
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s window-end-respawn-walk respawnLeft=%.1f back=%.1f finish=%d short=%.1f walk=%.1f dist=%d speed=%d goal=%s",
			now,
			ShortHeroName(bot),
			read.left,
			read.back or 0,
			PushRules.RAX_FINISH_SECONDS,
			(read.back or 0) + PushRules.RAX_FINISH_SECONDS - read.left,
			now - (changedAt or now),
			math.floor(read.dist or 0),
			math.floor(read.speed or 0),
			tostring(why)
		)
	)
end
-- Their living heroes not seen anywhere in the last PushRules.WINDOW_END_UNACCOUNTED_SECONDS (#87 D1,
-- PushRules.WindowEndUnaccounted): five last-seen reads, at most once a second per bot (Push.WindowEndWithdrawTick).
-- loc (optional): the bot's spot; the second answer then counts those of them seen within
-- PushRules.WINDOW_END_UNACCOUNTED_SECONDS and last seen within PushRules.WINDOW_END_EDGE_RADIUS of it (the enemy edge,
-- PushRules.WindowEndEdge; the same reads, Fu.GetLastSeenEnemiesNearLoc's rule).
function Push.WindowEndUnaccounted(loc)
	local sinceSeen = {}
	local near = 0
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			sinceSeen[#sinceSeen + 1] = seen ~= nil and seen.time_since_seen or false
			if
				loc ~= nil
				and seen ~= nil
				and seen.location ~= nil
				and type(seen.time_since_seen) == "number"
				and seen.time_since_seen < PushRules.WINDOW_END_UNACCOUNTED_SECONDS
				and Fu.GetLocationToLocationDistance(loc, seen.location) <= PushRules.WINDOW_END_EDGE_RADIUS
			then
				near = near + 1
			end
		end
	end
	return PushRules.WindowEndUnaccounted(sinceSeen), near
end
-- The walk ended out of danger (#87 D1 of 2026-12-30). Line (once per window end per bot, again after an enemy-edge
-- drop): [SHy-PUSH] window-end-safe dist= reach= margin= hg= anc= unaccounted= walk= walked= since= end= alive= enemies=
-- allies=. dist: to the nearest enemy tower within 1600 (-1: none; one tower read, on this line only); hg: 1 on their
-- high ground (never, on this line); walk: the walk's why (- when no walk ran: out of danger at the end already);
-- walked: seconds it ran; enemies / allies: the enemy-edge read (PushRules.WindowEndEdge; -1: not read).
function Push.LogWindowEndSafe(bot, state, adv, now, prev, changedAt, towerDist, ancientDist)
	if Fu.IsMeepoClone(bot) then
		return
	end
	local walked = prev ~= nil and prev.active
	local dist = towerDist
	local towers = bot:GetNearbyTowers(1600, true) or {}
	if Fu.IsValidBuilding(towers[1]) then
		dist = GetUnitToUnitDistance(bot, towers[1])
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s window-end-safe dist=%d reach=%d margin=%d hg=%d anc=%d unaccounted=%d walk=%s walked=%.1f since=%.0f end=%s alive=%d/%d enemies=%d allies=%d",
			now,
			ShortHeroName(bot),
			math.floor(dist or -1),
			PushRules.WINDOW_END_TOWER_REACH,
			PushRules.WINDOW_END_SAFE_MARGIN,
			(ancientDist >= 0 and ancientDist <= PushRules.WINDOW_END_DEEP_RADIUS) and 1 or 0,
			math.floor(ancientDist),
			state.unaccounted or -1,
			walked and tostring(prev.why) or "-",
			walked and (now - (prev.changedAt or now)) or 0,
			now - adv.windowEndAt,
			tostring(adv.windowEndWhy or "-"),
			Utils.GetNumOfAliveHeroes(false),
			Utils.GetNumOfAliveHeroes(true),
			state.edgeEnemies or -1,
			state.edgeAllies or -1
		)
	)
end
-- The no-return guard (#87 D1 of 2026-12-30): armed when the walk ends on safe, our half or a new window
-- (PushRules.WindowEndNoReturnArms), on the lane the bot pushed (PushRules.WindowEndLane, read when the walk began);
-- lifted by a group read (PushRules.WindowEndNoReturnLifts: allies within 1200, a group push it joins, the strength
-- close-out, the base close-out count); it lapses with the window end (25 s). While it holds, state.noReturnLane caps
-- that lane's push (PushRules.WindowEndPushCap). reads: the tick's counts, no new engine read. Lines (each once per
-- window end per bot): [SHy-PUSH] window-end-no-return state=armed|released by= lane= why= near= joiners= alive= theirs=
-- since=; state=capped from Push.LogNoReturnCapped.
function Push.WindowEndNoReturnTick(bot, state, adv, now, prev, withdraw, why, reads)
	local guard = state.noReturn
	if guard ~= nil and guard.endAt ~= adv.windowEndAt then
		guard = nil
		state.noReturn = nil
	end
	local armed = false
	if guard == nil and PushRules.WindowEndNoReturnArms(prev ~= nil and prev.active, withdraw, why) then
		-- The lane stamped when the walk began (a walk can outlive its window end, held through a short new window);
		-- with no walk running (safe at the end already), the push lane before this end.
		local lane = nil
		if prev ~= nil and prev.active then
			lane = state.walkLane
		else
			lane = PushRules.WindowEndLane(bot._pushThinkLane, bot._pushThinkAt, adv.windowEndAt)
		end
		guard = { endAt = adv.windowEndAt, lane = lane, by = why, at = now }
		state.noReturn = guard
		armed = true
	end
	if guard == nil or guard.released ~= nil then
		return
	end
	local lifts, liftWhy = false, nil
	if guard.lane ~= nil then
		lifts, liftWhy = PushRules.WindowEndNoReturnLifts(reads)
	end
	if lifts then
		guard.released = liftWhy
	else
		state.noReturnLane = guard.lane
	end
	if (armed or lifts) and not Fu.IsMeepoClone(bot) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-no-return state=%s by=%s lane=%s why=%s near=%d joiners=%d alive=%d/%d theirs=%d since=%.0f",
				now,
				ShortHeroName(bot),
				lifts and "released" or "armed",
				tostring(guard.by),
				tostring(guard.lane or "-"),
				tostring(liftWhy or "-"),
				(reads.near or 1) - 1,
				reads.joiners or 0,
				reads.alliesAlive or -1,
				reads.enemiesAlive or -1,
				(reads.enemiesAlive or 0) + (reads.respawnSoon or 0),
				now - adv.windowEndAt
			)
		)
	end
end
-- The guard capped a push back onto its lane (Push.GetPushDesire). Line (once per window end per bot): [SHy-PUSH]
-- window-end-no-return state=capped by= lane= desire= cap= held= since= set=. desire: the push before the cap; cap: the
-- walk's cap (the line's first form); held: seconds since the guard armed; set: the desire the guard gives that lane
-- (PushRules.WINDOW_END_NO_RETURN_DESIRE, games 328 / 329 fix). Printed for a push above the walk's cap, as before; a
-- lower one (a high-ground cap of 0.15, say) is set to it too, without a line.
function Push.LogNoReturnCapped(bot, state, lane, desire, set)
	local guard = state.noReturn
	if guard == nil or guard.loggedCap or Fu.IsMeepoClone(bot) or desire <= PushRules.WINDOW_END_PUSH_CAP then
		return
	end
	guard.loggedCap = true
	local now = DotaTime()
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s window-end-no-return state=capped by=%s lane=%s desire=%.2f cap=%.2f held=%.1f since=%.0f set=%.2f",
			now,
			ShortHeroName(bot),
			tostring(guard.by),
			tostring(lane),
			desire,
			PushRules.WINDOW_END_PUSH_CAP,
			now - (guard.at or now),
			now - (guard.endAt or now),
			set or 0
		)
	)
end
-- The walk home after a push window ends (PushRules.WindowEndWithdraw, #12 game 131 t=704-727: Lina stayed 23s at
-- Dire's bottom T1 after `advantage-end why=respawn` and died 1v3). Read at most every 0.25s per bot from
-- Push.GetPushDesire. Stamps bot._windowEndWithdraw = { at =, active =, why =, desire = }: farm's enemy-half withdraw
-- walks the bot to our nearest tower at that desire (mode_farm_generic.lua, why=window-end), team roam's help-core
-- stays out (mode_team_roam_generic.lua) and the push stays under PushRules.WINDOW_END_PUSH_CAP. Lines (once per
-- window end per bot): [SHy-PUSH] window-end-withdraw why=enemy-half|tower allies= enemyHalf= dist= since= end= hp=
-- (allies: our other heroes within PushRules.WINDOW_END_WITHDRAW_RADIUS; dist: to the nearest enemy tower, -1: none
-- within range; alive: heroes alive, ours/theirs), and window-end-stay why=fight-wins|finishing|allies (once per window
-- end and why). The allies stay needs us not fewer alive (game 132 fix), counting the enemies back within
-- PushRules.WINDOW_END_RESPAWN_SOON as alive (respawnSoon=), and is off deep in their base after end=respawn
-- (why=deep-base, deep=1; game 215 fix). Both lines end in theirs= (their heroes alive plus those back soon, what the
-- base close-out reads) and rax= (their barracks down). The base close-out (PushRules.CloseOutHolds, #87 game 244
-- decision) has its own line, once per 5s per bot: [SHy-PUSH] window-end-stay why=outnumber ours= theirs= rax= base=
-- deep= since= end= hp=.
function Push.WindowEndWithdrawTick(bot)
	local now = DotaTime()
	local state = bot._windowEndWithdraw
	if state ~= nil and now - state.at < 0.25 then
		return state
	end
	state = state or {}
	bot._windowEndWithdraw = state
	-- The answer before this tick, for the latch (PushRules.WindowEndLatch, game 186 fix).
	local prev = state.latch
	state.latch = nil
	state.at, state.active, state.why = now, false, nil
	-- The no-return guard's lane (#87 D1, PushRules.WindowEndPushCap): set again below on every tick it holds.
	state.noReturnLane = nil
	state.desire = PushRules.WINDOW_END_WITHDRAW_DESIRE
	local adv = advantageByTeam[GetTeam()]
	if adv == nil or adv.windowEndAt == nil or now - adv.windowEndAt > PushRules.WINDOW_END_WITHDRAW_SECONDS then
		return state
	end
	local windowStart = adv.windowEndStartAt or (adv.windowEndAt - 60)
	if (bot._windowPushAt or -999) < windowStart or not bot:IsAlive() then
		return state
	end
	-- Which window end this is: farm picks one walk-home goal per window end (mode_farm_generic.lua window-end-goal).
	state.endAt = adv.windowEndAt
	local radius = PushRules.WINDOW_END_WITHDRAW_RADIUS
	local towers = bot:GetNearbyTowers(PushRules.WINDOW_END_TOWER_RANGE, true) or {}
	local towerDist = -1
	if Fu.IsValidBuilding(towers[1]) then
		towerDist = GetUnitToUnitDistance(bot, towers[1])
	end
	local target = bot:GetAttackTarget()
	local inFight = bot:WasRecentlyDamagedByAnyHero(2)
		or Fu.IsValidHero(target)
			and target:GetTeam() ~= bot:GetTeam()
			and GetUnitToUnitDistance(bot, target) <= radius
	-- The allies near: the most seen within WINDOW_END_ALLIES_RADIUS over the last WINDOW_END_ALLIES_SECONDS (game 186
	-- t=1629-1652: a group walking to the top T2 counted 2, 1, 2 allies within 1200 from one tick to the next).
	local alliesNow = #(Fu.GetAlliesNearLoc(bot:GetLocation(), PushRules.WINDOW_END_ALLIES_RADIUS) or {})
	local samples = state.allySamples or {}
	state.allySamples = samples
	samples[#samples + 1] = { t = now, n = alliesNow }
	while #samples > 0 and samples[1].t < now - PushRules.WINDOW_END_ALLIES_SECONDS do
		table.remove(samples, 1)
	end
	local alliesNear = alliesNow
	for _, sample in ipairs(samples) do
		alliesNear = math.max(alliesNear, sample.n)
	end
	-- The fight-wins stay's count (#87, 2026-12-28 decision): our heroes within WINDOW_END_FIGHT_RADIUS now, the bot
	-- counted.
	local fightAllies = #(Fu.GetAlliesNearLoc(bot:GetLocation(), PushRules.WINDOW_END_FIGHT_RADIUS) or {})
	local enemyHalf = Fu.IsInEnemyArea(bot)
	-- Enemies back within WINDOW_END_RESPAWN_SOON count as alive for the allies / join stays (game 215 fix, t=4950).
	-- Both counts come from one read now (KillWindow.EnemiesAliveAndBack, #87 game 257 fix): the alive count kept a
	-- second per bot (Fu.GetNumOfAliveHeroes) missed an enemy who had just respawned, so the base close-out stayed on
	-- theirs=3 for one tick. Ours is read now too (Utils.GetNumOfAliveHeroes, no cache).
	local alliesAlive = Utils.GetNumOfAliveHeroes(false)
	local enemiesAlive, respawnSoon = KillWindow.EnemiesAliveAndBack(PushRules.WINDOW_END_RESPAWN_SOON)
	-- The kept counts, only to log when they differ (the case the fix is for). Line (once per 5s per bot):
	-- [SHy-PUSH] window-end-count ours= theirs= alive= soon= keptOurs= keptAlive=.
	local keptOurs, keptAlive = Fu.GetNumOfAliveHeroes(false), Fu.GetNumOfAliveHeroes(true)
	if
		(keptOurs ~= alliesAlive or keptAlive ~= enemiesAlive)
		and now >= (bot._windowEndCountLogAt or -999)
		and not Fu.IsMeepoClone(bot)
	then
		bot._windowEndCountLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-count ours=%d theirs=%d alive=%d soon=%d keptOurs=%d keptAlive=%d",
				now,
				ShortHeroName(bot),
				alliesAlive,
				enemiesAlive + respawnSoon,
				enemiesAlive,
				respawnSoon,
				keptOurs,
				keptAlive
			)
		)
	end
	-- Deep in their base (near their Ancient) after their respawn ended the window: kept for this window end, so a bot
	-- walking out does not stay again at the radius' edge (game 215 fix, t=4424).
	local respawnEnd = adv.windowEndWhy == "respawn"
	if respawnEnd and state.deepEnd ~= adv.windowEndAt then
		local enemyAncient = GetAncient(GetOpposingTeam())
		if enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) <= PushRules.WINDOW_END_DEEP_RADIUS then
			state.deepEnd = adv.windowEndAt
		end
	end
	local deepBase = state.deepEnd == adv.windowEndAt
	-- In their base after any window end (#87 item 312): no allies or join stay there. Kept for this window end like
	-- deepEnd, so a bot walking out does not stay again at the radius' edge. ancientDist: the stay / withdraw line's anc=.
	local theirAncient = GetAncient(GetOpposingTeam())
	local ancientDist = theirAncient ~= nil and GetUnitToUnitDistance(bot, theirAncient) or -1
	if ancientDist >= 0 and ancientDist <= PushRules.WINDOW_END_DEEP_RADIUS then
		state.inBaseEnd = adv.windowEndAt
	end
	local inBase = state.inBaseEnd == adv.windowEndAt
	-- Out of danger (#87 D1 of 2026-12-30, PushRules.WindowEndSafe): off their high ground and no enemy tower within
	-- WINDOW_END_TOWER_RANGE (the towers read above), with fewer than 3 of theirs unaccounted for. Kept for this window
	-- end once the walk ended on it. The unaccounted count (five last-seen reads) only on a tick whose spot is safe in
	-- their half, at most once a second per bot.
	-- The enemy edge (PushRules.WindowEndEdge, #87 D1 fix after games 328 / 329): their heroes last seen near the bot
	-- against ours, read with the unaccounted count (the same five last-seen reads, plus our five heroes' distances),
	-- also while a safe answer is kept: it is dropped when the edge turns (enemies came to the bot) and the walk goes on
	-- (window-end-edge-wait latched=1). The kept spot (tower, high ground) is not read again, as before.
	local safe = state.safeEnd == adv.windowEndAt
	local safeWhy = safe and "safe" or nil
	local edgeDropped = false
	if enemyHalf then
		local spot = safe
		if not safe then
			spot, safeWhy = PushRules.WindowEndSafeSpot(ancientDist, towerDist)
		end
		if spot then
			if state.unaccountedEnd ~= adv.windowEndAt or now - (state.unaccountedAt or -999) >= 1 then
				local loc = bot:GetLocation()
				state.unaccounted, state.edgeEnemies = Push.WindowEndUnaccounted(loc)
				state.edgeAllies = #(Fu.GetAlliesNearLoc(loc, PushRules.WINDOW_END_EDGE_ALLIES_RADIUS) or {})
				state.unaccountedAt, state.unaccountedEnd = now, adv.windowEndAt
			end
			if safe then
				if PushRules.WindowEndEdge(state.edgeEnemies, state.edgeAllies) then
					safe, safeWhy, edgeDropped = false, "enemies", true
					state.safeEnd, state.edgeDropEnd = nil, adv.windowEndAt
				end
			else
				safe, safeWhy = PushRules.WindowEndSafe({
					ancientDist = ancientDist,
					towerDist = towerDist,
					unaccounted = state.unaccounted,
					enemiesNear = state.edgeEnemies,
					alliesNear = state.edgeAllies,
				})
			end
		end
	end
	-- The base close-out (PushRules.CloseOutHolds, #87 game 244 decision): their barracks down, and the bot in their
	-- base (within WINDOW_END_DEEP_RADIUS of their Ancient, or deep after this end=respawn) when one is.
	local raxDown = Push.EnemyBarracksDown()
	local enemyBase = false
	if raxDown > 0 then
		local enemyAncient = GetAncient(GetOpposingTeam())
		enemyBase = deepBase
			or enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) <= PushRules.WINDOW_END_DEEP_RADIUS
	end
	local theirs = enemiesAlive + respawnSoon
	-- Their tier 3 and tier 4 towers standing: with none left, more of ours stay against four too (#405).
	local towersUp = HgMany.BaseTowersUp(GetTeam())
	-- Both of their T4s down (Q49 of 2026-12-29): no deep-base or in-base walk home (PushRules.WindowEndWithdraw).
	local t4sDown = HgMany.T4sDown(GetTeam())
	-- A group push this bot was asked into lately (the group-join in Push.GetPushDesireHelper), game 186 fix.
	local join = bot._groupJoinSeen
	local joinFresh = join ~= nil and now - join.at <= PushRules.WINDOW_END_ALLIES_SECONDS
	local losing = adv.windowEndWhy == "losing-fight"
	-- A won game whose strength push runs now (Push.StrengthCloseOut, #405 / #87): no walk home (why=strength-go).
	local closeOut, closeWhy = Push.StrengthCloseOut()
	local raxRead = Push.WindowEndRaxRead(bot)
	local windowOn = adv.desire ~= nil and now - (adv.at or -999) <= 2
	-- An enemy hero died since this window end (ReadAdvantage's lastEnemyDeathAt; read at the window end itself, a death
	-- keeps the window, so only a later one counts).
	local deathSinceEnd = (adv.lastEnemyDeathAt or -999) > adv.windowEndAt
	local withdraw, why, fightRefused = PushRules.WindowEndWithdraw({
		closeOut = closeOut,
		joiners = joinFresh and join.joiners or nil,
		windowOn = windowOn,
		-- After a losing-fight end, only a window after a new enemy death ends the walk (#87 item 343).
		deathSinceEnd = deathSinceEnd,
		sinceEnd = now - adv.windowEndAt,
		pushedIn = true,
		enemyHalf = enemyHalf,
		towerNear = towerDist >= 0,
		alliesNear = alliesNear,
		finishing = now - (bot._finishHoldActiveAt or -999) <= 1,
		-- A barracks that falls within 3 s (Q3 of 2026-12-29, Push.WindowEndRaxRead): why=finishing-rax.
		raxFinishing = raxRead ~= nil and raxRead.fits,
		inFight = inFight,
		stronger = inFight and Fu.WeAreStronger(bot, radius) or false,
		-- A hurt bot alone gets no fight-wins stay (game 213 fix, why=low-alone).
		hp = Fu.GetHP(bot),
		-- The fight-wins stay holds only with 2 allies within 1200 (#87, 2026-12-28 decision).
		fightAllies = fightAllies,
		-- The allies stay only while we are not fewer (game 132 fix, t=1755-1769: alive=4/5 under Dire's mid T2).
		alliesAlive = alliesAlive,
		enemiesAlive = enemiesAlive,
		respawnSoon = respawnSoon,
		respawnEnd = respawnEnd,
		deepBase = deepBase,
		-- In their base after any window end: no allies or join stay (#87 item 312).
		inBase = inBase,
		-- The losing-fight exit takes the whole group home (the allies / fight-wins stays are off).
		losing = losing,
		-- The base close-out (why=outnumber).
		enemyBase = enemyBase,
		raxDown = raxDown,
		towersUp = towersUp,
		t4sDown = t4sDown,
		-- Out of danger: the walk ends here (why=safe, #87 D1).
		safe = safe,
	})
	withdraw, why, state.outnumberSince = PushRules.CloseOutSettled(prev, now, withdraw, why, state.outnumberSince)
	local changedAt, held, heldBy
	-- A won fight held off while the walk home is young (#87 item 315): logged below.
	local answerWhy = why
	-- A new window while the walk runs: does the enemy respawn before the bot could walk back and finish (O2 of
	-- 2026-12-29, Push.RespawnWalkRead)? Read only on such a tick.
	local respawnRead = nil
	if prev ~= nil and prev.active and not withdraw and why == "window" then
		respawnRead = Push.RespawnWalkRead(bot, state, adv, now)
	end
	withdraw, why, changedAt, held, heldBy =
		PushRules.WindowEndLatch(prev, now, withdraw, why, losing, respawnRead ~= nil and respawnRead.keep)
	state.latch = { active = withdraw, why = why, changedAt = changedAt }
	state.active, state.why = withdraw, why
	-- Where a walk home began (its fight spot), for the respawn read above, and the lane it pushed (the no-return guard).
	if withdraw and (prev == nil or not prev.active) then
		state.walkFrom = bot:GetLocation()
		state.walkLane = PushRules.WindowEndLane(bot._pushThinkLane, bot._pushThinkAt, adv.windowEndAt)
	end
	Push.LogWindowEndQ3(bot, state, adv, now, answerWhy, heldBy, changedAt, withdraw, why, raxRead)
	Push.LogRespawnWalk(bot, state, adv, now, heldBy, changedAt, why, respawnRead)
	-- A new window kept off a losing-fight walk (#87 item 343). Line (once per window end per bot): [SHy-PUSH]
	-- window-end-losing-walk window= dead= lastDeath= walk= hp=. lastDeath: seconds since an enemy died (-: none seen).
	if
		windowOn
		and losing
		and not deathSinceEnd
		and withdraw
		and state.loggedLosingWalk ~= adv.windowEndAt
		and not Fu.IsMeepoClone(bot)
	then
		state.loggedLosingWalk = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-losing-walk window=%s dead=%s lastDeath=%s walk=%s hp=%.2f since=%.0f",
				now,
				ShortHeroName(bot),
				tostring(adv.why),
				tostring(adv.dead or "-"),
				adv.lastEnemyDeathAt ~= nil and string.format("%.0f", now - adv.lastEnemyDeathAt) or "-",
				tostring(why),
				Fu.GetHP(bot),
				now - adv.windowEndAt
			)
		)
	end
	-- The walk ended out of danger (#87 D1): kept for this window end, so the walk does not start again at the edge.
	if not withdraw and why == "safe" and state.safeEnd ~= adv.windowEndAt then
		state.safeEnd = adv.windowEndAt
		Push.LogWindowEndSafe(bot, state, adv, now, prev, changedAt, towerDist, ancientDist)
	end
	-- A safe spot refused for 3+ unaccounted enemies: the walk keeps the old end (line once per window end per bot).
	if
		withdraw
		and safeWhy == "unaccounted"
		and state.loggedSafeWait ~= adv.windowEndAt
		and not Fu.IsMeepoClone(bot)
	then
		state.loggedSafeWait = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-unseen-wait why=unaccounted unaccounted=%d need=%d walk=%s dist=%d anc=%d since=%.0f end=%s",
				now,
				ShortHeroName(bot),
				state.unaccounted or -1,
				PushRules.WINDOW_END_UNACCOUNTED_MIN,
				tostring(why),
				math.floor(towerDist),
				math.floor(ancientDist),
				now - adv.windowEndAt,
				tostring(adv.windowEndWhy or "-")
			)
		)
	end
	-- Not safe for the enemy edge (PushRules.WindowEndEdge): a safe spot refused (latched=0), or a kept safe answer
	-- dropped as enemies came to the bot (latched=1). Line (once per window end per bot and kind): [SHy-PUSH]
	-- window-end-edge-wait why=enemies latched= enemies= allies= radius= alliesRadius= walk= dist= anc= hp= since= end=
	-- alive=. enemies: theirs last seen within radius in the last 5 s; allies: ours within alliesRadius, the bot counted.
	-- After a drop the refusals that follow are not printed again (latched=0 only for a first answer refused).
	if
		withdraw
		and safeWhy == "enemies"
		and (edgeDropped or state.edgeDropEnd ~= adv.windowEndAt)
		and not Fu.IsMeepoClone(bot)
	then
		local key = tostring(adv.windowEndAt) .. (edgeDropped and ":1" or ":0")
		if state.loggedEdgeWait ~= key then
			state.loggedEdgeWait = key
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s window-end-edge-wait why=enemies latched=%d enemies=%d allies=%d radius=%d alliesRadius=%d walk=%s dist=%d anc=%d hp=%.2f since=%.0f end=%s alive=%d/%d",
					now,
					ShortHeroName(bot),
					edgeDropped and 1 or 0,
					state.edgeEnemies or -1,
					state.edgeAllies or -1,
					PushRules.WINDOW_END_EDGE_RADIUS,
					PushRules.WINDOW_END_EDGE_ALLIES_RADIUS,
					tostring(why),
					math.floor(towerDist),
					math.floor(ancientDist),
					Fu.GetHP(bot),
					now - adv.windowEndAt,
					tostring(adv.windowEndWhy or "-"),
					alliesAlive,
					enemiesAlive
				)
			)
		end
	end
	-- The no-return guard (#87 D1, PushRules.WindowEndNoReturnArms / WindowEndNoReturnLifts): after the walk ends on
	-- safe, our half or a new window, a push back onto the same lane stays under the cap until a group read allows it.
	Push.WindowEndNoReturnTick(bot, state, adv, now, prev, withdraw, why, {
		near = fightAllies,
		joiners = joinFresh and join.joiners or nil,
		alliesAlive = alliesAlive,
		enemiesAlive = enemiesAlive,
		respawnSoon = respawnSoon,
		closeOut = closeOut,
		raxDown = raxDown,
		towersUp = towersUp,
		losing = losing,
	})
	-- Which of the two won when a group-join and the walk home both wanted this bot (game 186 fix): winner=join
	-- (the group push keeps it there), or winner=home why=losing|fewer-alive|few-joiners|held (the walk goes on).
	if joinFresh and now >= (bot._joinVsHomeLogAt or -999) and not Fu.IsMeepoClone(bot) then
		local winner, whyWon = nil, nil
		if not withdraw and why == "join" then
			winner, whyWon = "join", "joiners=" .. tostring(join.joiners)
		elseif withdraw then
			winner = "home"
			if held then
				whyWon = "held"
			elseif losing then
				whyWon = "losing"
			elseif why == "deep-base" then
				whyWon = "deep-base"
			elseif alliesAlive < enemiesAlive + respawnSoon then
				whyWon = "fewer-alive"
			else
				whyWon = "few-joiners"
			end
		end
		if winner ~= nil then
			bot._joinVsHomeLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s join-vs-home winner=%s why=%s lane=%s joiners=%d allies=%d alive=%d/%d",
					now,
					ShortHeroName(bot),
					winner,
					whyWon,
					tostring(join.lane),
					join.joiners or 0,
					alliesNear - 1,
					alliesAlive,
					enemiesAlive
				)
			)
		end
	end
	-- The allies stay is logged too, once per window end and why (game 132: it was silent, so the log could not show
	-- why four bots stayed).
	-- A low-alone walk prints apart (game 213 fix), also after an earlier withdraw line of the same window end.
	-- A deep-base walk prints apart too (game 215 fix): the bot may have printed an allies stay at the end.
	local logKey = withdraw
			and (why == "low-alone" and "loggedLowAlone" or why == "deep-base" and "loggedDeep" or "loggedWithdraw")
		or (why == "fight-wins" or why == "finishing" or why == "allies" or why == "join") and ("loggedStay-" .. why)
		or nil
	if logKey ~= nil and state[logKey] ~= adv.windowEndAt and not Fu.IsMeepoClone(bot) then
		state[logKey] = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s %s why=%s allies=%d enemyHalf=%s dist=%d since=%.0f end=%s hp=%.2f alive=%d/%d respawnSoon=%d deep=%d theirs=%d rax=%d near=%d anc=%d base=%d",
				now,
				ShortHeroName(bot),
				withdraw and "window-end-withdraw" or "window-end-stay",
				why,
				alliesNear - 1,
				tostring(enemyHalf),
				math.floor(towerDist),
				now - adv.windowEndAt,
				tostring(adv.windowEndWhy or "-"),
				Fu.GetHP(bot),
				alliesAlive,
				enemiesAlive,
				respawnSoon,
				deepBase and 1 or 0,
				theirs,
				raxDown,
				fightAllies - 1,
				math.floor(ancientDist),
				inBase and 1 or 0
			)
		)
	end
	-- A won fight refused its stay for too few allies near (#87, 2026-12-28 decision: "the stay holds only with 2 allies
	-- within 1200, else the walk home goes on"). Line (once per window end per bot): [SHy-PUSH] window-end-fight-refused
	-- near= need= walking= why= hp= alive= since= end=. near: our other heroes within 1200 now; need: the others it
	-- takes; walking: 1 when the walk home was already on (the stay used to end it, game 276 t=2827); why: the answer
	-- that took over (deep-base / enemy-half / tower walk on, or a strength-go / outnumber stay). A stay that holds
	-- prints window-end-stay why=fight-wins with near= at the end.
	if fightRefused and state.loggedFightRefused ~= adv.windowEndAt and not Fu.IsMeepoClone(bot) then
		state.loggedFightRefused = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-fight-refused near=%d need=%d walking=%d why=%s hp=%.2f alive=%d/%d since=%.0f end=%s",
				now,
				ShortHeroName(bot),
				fightAllies - 1,
				PushRules.WINDOW_END_FIGHT_ALLIES - 1,
				(prev ~= nil and prev.active) and 1 or 0,
				tostring(why),
				Fu.GetHP(bot),
				alliesAlive,
				enemiesAlive,
				now - adv.windowEndAt,
				tostring(adv.windowEndWhy or "-")
			)
		)
	end
	-- The deep-base / in-base walk home skipped with both of their T4s down (Q49). Line (once per window end per bot):
	-- [SHy-PUSH] window-end-t4s-down withdraw= why= deep= base= allies= joiners= alive= end= anc=. why: the answer
	-- instead (allies / join stay, or the enemy-half / tower walk when too few of ours are there or alive).
	if t4sDown and (deepBase or inBase) and state.loggedT4sDown ~= adv.windowEndAt and not Fu.IsMeepoClone(bot) then
		state.loggedT4sDown = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-t4s-down withdraw=%s why=%s deep=%d base=%d allies=%d joiners=%d alive=%d/%d theirs=%d end=%s anc=%d",
				now,
				ShortHeroName(bot),
				tostring(withdraw),
				tostring(why),
				deepBase and 1 or 0,
				inBase and 1 or 0,
				alliesNear - 1,
				joinFresh and (join.joiners or 0) or 0,
				alliesAlive,
				enemiesAlive,
				theirs,
				tostring(adv.windowEndWhy or "-"),
				math.floor(ancientDist)
			)
		)
	end
	-- A won fight did not end a young walk home (#87 item 315, PushRules.WindowEndLatch). Line (once per window end per
	-- bot): [SHy-PUSH] window-end-fight-held walk= since= near= hp= alive= end=. walk: the walk's why; since: seconds the
	-- walk has run; near: our other heroes within 1200 now.
	if held and answerWhy == "fight-wins" and state.loggedFightHeld ~= adv.windowEndAt and not Fu.IsMeepoClone(bot) then
		state.loggedFightHeld = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-fight-held walk=%s since=%.1f near=%d hp=%.2f alive=%d/%d end=%s",
				now,
				ShortHeroName(bot),
				tostring(why),
				now - (changedAt or now),
				fightAllies - 1,
				Fu.GetHP(bot),
				alliesAlive,
				enemiesAlive,
				tostring(adv.windowEndWhy or "-")
			)
		)
	end
	-- The base close-out kept the bot in their base (#87 game 244 decision), once per 5s per bot.
	if why == "outnumber" and now >= (bot._windowEndOutnumberLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._windowEndOutnumberLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-stay why=outnumber ours=%d theirs=%d rax=%d base=%s deep=%d since=%.0f end=%s hp=%.2f towers=%d soon=%d",
				now,
				ShortHeroName(bot),
				alliesAlive,
				theirs,
				raxDown,
				tostring(enemyBase),
				deepBase and 1 or 0,
				now - adv.windowEndAt,
				tostring(adv.windowEndWhy or "-"),
				Fu.GetHP(bot),
				towersUp,
				respawnSoon
			)
		)
	end
	-- The close-out kept the bot at the push (#405 / #87). Line (once per window end per bot): [SHy-PUSH]
	-- window-end-withdraw-skip why=strength-go close=lead|dead.
	if why == "strength-go" and state.loggedStrengthGo ~= adv.windowEndAt and not Fu.IsMeepoClone(bot) then
		state.loggedStrengthGo = adv.windowEndAt
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-withdraw-skip why=strength-go close=%s allies=%d enemyHalf=%s since=%.0f end=%s hp=%.2f alive=%d/%d respawnSoon=%d deep=%d",
				now,
				ShortHeroName(bot),
				tostring(closeWhy),
				alliesNear - 1,
				tostring(enemyHalf),
				now - adv.windowEndAt,
				tostring(adv.windowEndWhy or "-"),
				Fu.GetHP(bot),
				alliesAlive,
				enemiesAlive,
				respawnSoon,
				deepBase and 1 or 0
			)
		)
	end
	return state
end
-- The pull-out of a lone bot from a high-ground gather (#12, game 101 t=1895-1940: Death Prophet waited alone at the
-- mid gather spot below Dire's high ground, `atSpot=1` for 20s; the window ended at 1916, the strength push kept him in
-- push mode near the spot, and he died there 1v5 at 1940). A gather on a lane that ends without the group's "go" (the
-- high-ground read gives no gather, or the push stopped renewing it for 1s+) with the bot alone (no ally within 1600)
-- within 3000 of the spot, and the window it gathered in gone, an enemy back alive, or the gather given up
-- (PushRules.HgPullOut): for
-- HG_PULL_OUT_SECONDS the lane's push desire is at least HG_PULL_OUT_DESIRE and PushThink walks the bot to our
-- outermost tower on that lane (our fountain when none stands). It ends early when an ally comes within 1600 or the bot
-- is within 600 of the point. Lines: hg-pull-out (start), hg-pull-out-end why=joined|arrived|timeout|dead.
function Push.HgGatherEnded(bot, lane, active, gaveUp)
	local now = DotaTime()
	local enemiesAlive = 0
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			enemiesAlive = enemiesAlive + 1
		end
	end
	local adv = advantageByTeam[GetTeam()]
	local alliesNear = #(getCachedAlliesNearLoc(bot:GetLocation(), 1600) or {})
	local spotDist = active.spot ~= nil and GetUnitToLocationDistance(bot, active.spot) or 0
	local pull, why = PushRules.HgPullOut({
		alliesNear = alliesNear,
		spotDist = spotDist,
		gaveUp = gaveUp,
		windowOn = adv ~= nil and adv.desire ~= nil and now - (adv.at or -999) <= 2,
		windowWasOn = active.windowOn == true,
		enemiesAlive = enemiesAlive,
		enemiesAliveAtStart = active.enemiesAlive,
	})
	if not pull or not bot:IsAlive() then
		return
	end
	local tower = getAllyLaneTower(GetTeam(), lane)
	local to = tower ~= nil and tower:GetLocation() or Fu.GetTeamFountain()
	bot._hgPullOut = { lane = lane, to = to, start = now, untilAt = now + PushRules.HG_PULL_OUT_SECONDS, why = why }
	if not Fu.IsMeepoClone(bot) then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s hg-pull-out why=%s lane=%s allies=%d spotDist=%d enemiesAlive=%d was=%s dist=%d hp=%.2f",
				now,
				ShortHeroName(bot),
				why,
				tostring(lane),
				alliesNear,
				math.floor(spotDist),
				enemiesAlive,
				tostring(active.enemiesAlive or "-"),
				math.floor(GetUnitToLocationDistance(bot, to)),
				Fu.GetHP(bot)
			)
		)
	end
end
-- From Push.GetPushDesire after the helper: notices a gather the helper stopped renewing (Push.HgGatherEnded), ends a
-- pull-out, and raises the lane's desire while one runs.
function Push.HgPullOutDesire(bot, lane, desire)
	local now = DotaTime()
	local active = bot._hgGatherActive
	if active ~= nil and active.lane == lane and now - (active.at or -999) > 1 then
		bot._hgGatherActive = nil
		Push.HgGatherEnded(bot, lane, active, false)
	end
	local pull = bot._hgPullOut
	if pull == nil or pull.lane ~= lane then
		return desire
	end
	local endWhy = nil
	if not bot:IsAlive() then
		endWhy = "dead"
	elseif now >= pull.untilAt then
		endWhy = "timeout"
	elseif #(getCachedAlliesNearLoc(bot:GetLocation(), 1600) or {}) >= 2 then
		endWhy = "joined"
	elseif GetUnitToLocationDistance(bot, pull.to) <= 600 then
		endWhy = "arrived"
	end
	if endWhy ~= nil then
		bot._hgPullOut = nil
		if not Fu.IsMeepoClone(bot) then
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s hg-pull-out-end why=%s lane=%s held=%.1f hp=%.2f",
					now,
					ShortHeroName(bot),
					endWhy,
					tostring(lane),
					now - pull.start,
					Fu.GetHP(bot)
				)
			)
		end
		return desire
	end
	pull.activeAt = now
	return math.max(desire, PushRules.HG_PULL_OUT_DESIRE)
end
-- A camp near the gather spot to farm while the group gathers (PushRules.GatherAct): the nearest within
-- PushRules.GATHER_CAMP_RADIUS of the spot that is ours or covered by our wave (FarmRules.EnemyCampCovered: our lane
-- front on the camp's lane at least as deep toward their Ancient), not an ancient camp, no enemy hero seen within 1600
-- of it in the last 5s, and not found empty in the last 60s. Every 2s per bot. Returns { key =, location = } or nil.
function Push.GatherCamp(bot, spot)
	local now = DotaTime()
	local pick = bot._gatherCampPick
	if pick ~= nil and now - pick.at < 2 and now >= pick.at then
		return pick.camp
	end
	local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
	local enemyAncient = GetAncient(GetOpposingTeam())
	bot._gatherCampEmpty = bot._gatherCampEmpty or {}
	local best, bestDist = nil, PushRules.GATHER_CAMP_RADIUS
	for _, spawner in pairs(spot ~= nil and GetNeutralSpawners() or {}) do
		local location = spawner ~= nil and spawner.location or nil
		local dist = location ~= nil and getLocationToLocationDistance(location, spot) or math.huge
		local key = location ~= nil and string.format("%.0f,%.0f", location.x, location.y) or ""
		if
			dist <= bestDist
			and now >= (bot._gatherCampEmpty[key] or -999)
			and not Fu.Site.IsAncientCamp(spawner)
			and #(Fu.GetLastSeenEnemiesNearLoc(location, 1600) or {}) == 0
		then
			local allowed = not Fu.Site.IsEnemyCamp(spawner)
			if not allowed and enemyAncient ~= nil then
				local campLane, laneDist = nil, math.huge
				for _, candidate in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
					local along = GetAmountAlongLane(candidate, location)
					if along ~= nil and along.distance < laneDist then
						campLane, laneDist = candidate, along.distance
					end
				end
				if campLane ~= nil then
					local ancientLocation = enemyAncient:GetLocation()
					allowed = FarmRules.EnemyCampCovered(
						getLocationToLocationDistance(GetLaneFrontLocation(GetTeam(), campLane, 0), ancientLocation),
						getLocationToLocationDistance(location, ancientLocation)
					)
				end
			end
			if allowed then
				best, bestDist = { key = key, location = location }, dist
			end
		end
	end
	bot._gatherCampPick = { at = now, camp = best }
	return best
end
-- Walk to the camp and hit its weakest neutral; false (and the camp marked empty for 60s) when nothing is left there.
function Push.GatherCampThink(bot, camp)
	local location = camp.location
	if GetUnitToLocationDistance(bot, location) > 600 then
		bot:Action_MoveToLocation(location)
		return true
	end
	local target = nil
	for _, creep in ipairs(bot:GetNearbyNeutralCreeps(1000) or {}) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and not Fu.IsRoshan(creep)
			and not Fu.IsTormentor(creep)
			and GetUnitToLocationDistance(creep, location) <= 800
			and (target == nil or creep:GetHealth() < target:GetHealth())
		then
			target = creep
		end
	end
	if target ~= nil then
		bot:Action_AttackUnit(target, true)
		return true
	end
	bot._gatherCampEmpty = bot._gatherCampEmpty or {}
	bot._gatherCampEmpty[camp.key] = DotaTime() + 60
	bot._gatherCampPick = nil
	return false
end
-- While a push waits (PushRules.GatherAct, #12 game 099 21:18-21:55): enemy lane creeps on the bot and no enemy hero
-- near: hit that wave, or step out of the creeps' range under an enemy tower or when hurt; at the hg-gather spot with
-- nothing on it: farm a camp near the spot until the group is ready. where: "front" (the push's creep step) or "gather"
-- (the hg-gather wait at spot). Returns true when it gave an order. A wave an enemy Roshan's Banner protects: the banner
-- first (act=banner why=protected), and no protected creep is ever the target.
-- Line: [SHy-PUSH] gather-act act= why= where= attackers= toDie= hp= camp= waited= target= spotDist= banner=<dist to the
-- nearest enemy banner|-> protected=<protected creeps within 1200> inBanner=<1: an act=creeps target a banner protects>
-- summon=<the enemy summon on us (Push.GatherSummon)|-> kill=<seconds the group needs for it|-> (on change, else every
-- 5s). target= names the unit hit (act=creeps / banner) or stepped away from (why=summon).
-- Seconds since this bot's gather wait began, or nil when it is not waiting (no wait answer in the last second: the
-- bot left push mode, or the wait ended).
function Push.GatherWaitAge(bot)
	local state = bot._gatherWaitState
	local now = DotaTime()
	-- 2s grace: a 1s think gap used to drop the wait and let PushThink thrash (game 109 SB t=1696-1699).
	if state == nil or now - (state.lastAt or -999) > 2 or now < state.start then
		return nil
	end
	return now - state.start
end
-- A wait that still holds (PushRules.GATHER_WAIT_HOLD): PushThink asks Push.GatherAct again though no creep hits the
-- bot any more, so the push's own step does not walk it straight back into the wave.
function Push.GatherWaitHolding(bot)
	local age = Push.GatherWaitAge(bot)
	return age ~= nil and age < PushRules.GATHER_WAIT_HOLD or Push.GatherSpotHolding(bot)
end
-- A no-target step-out's spot that still holds (PushRules.GatherSpotHold, game 106 fix A.5): renewed by Push.GatherAct
-- within the last 2s (game 109: a 1s gap dropped the hold into to-front / approach and STUCK, SB t=1696-1699).
function Push.GatherSpotHolding(bot)
	local spotHold = bot._gatherSpotHold
	return spotHold ~= nil and DotaTime() - (spotHold.lastAt or -999) <= 2 and DotaTime() >= spotHold.start
end
-- The step-out block after a clean spot end (PushRules.GATHER_SPOT_BLOCK): PushThink asks GatherAct so block-hold can
-- stand at the last spot even when creep damage has aged out (game 109 ES t=993).
function Push.GatherSpotBlocked(bot)
	return DotaTime() < (bot._gatherSpotBlockUntil or -999)
end
-- The creep this bot hits in a gather act is kept as its target (PushRules.GatherAct "latch", game 107 fix A.4), so
-- PushThink asks Push.GatherAct again though no creep hits the bot (its creep turned to our wave).
function Push.GatherCreepLatched(bot)
	local latch = bot._gatherCreepLatch
	-- A banner hit in the last second (PushRules.GatherAct banner) counts too: the bot stays on it with no creep on it.
	return latch ~= nil and DotaTime() - (latch.lastAt or -999) <= 1 or DotaTime() - (bot._gatherBannerAt or -999) <= 1
end
-- Line (3s per bot): [SHy-PUSH] gather-latch-end why=dead|left|tower|closed|timeout|lapsed|window-far|<the act's why>
-- held= hp=.
function Push.EndGatherLatch(bot, why)
	local latch = bot._gatherCreepLatch
	bot._gatherCreepLatch = nil
	local now = DotaTime()
	if latch == nil or Fu.IsMeepoClone(bot) or now < (bot._gatherLatchLogAt or -999) then
		return
	end
	bot._gatherLatchLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s gather-latch-end why=%s held=%.1f hp=%.2f",
			now,
			ShortHeroName(bot),
			tostring(why),
			now - (latch.start or now),
			Fu.GetHP(bot)
		)
	)
end
-- The enemy lane creep a gather act hits at our own base (PushRules.GatherOwnBase; #12, live game on build 38657b6
-- t=3344-3354: Dire Huskar stepped 700 back from the Radiant wave at his own mid barracks for 9s on `why=low` at HP
-- 0.31), or nil: an enemy hero within 1600 or an enemy tower near (enemyTowers: Push.GatherAct's list) keeps the old
-- rules. target: the creep the act already picked (on the bot, or its latch); else the lowest-HP enemy lane creep within
-- attack range + 300 that no enemy banner protects (bannerLocs: Push.GatherBanners). Buildings: our standing T3s,
-- barracks, T4s and Ancient (Push.OwnBaseNearest). Second value: the bot itself stands at our base by the same read
-- (PushRules.GatherAct atOwnBase, #87 item 222).
function Push.GatherOwnBaseTarget(bot, enemyTowers, target, bannerLocs)
	-- Cheap reads first: no building scan while a hero or an enemy tower is near.
	if #enemyTowers > 0 then
		return nil, false
	end
	local heroesNear = #(bot:GetNearbyHeroes(1600, true, BotMode.None) or {})
	if heroesNear > 0 then
		return nil, false
	end
	local nearest = Push.OwnBaseNearest()
	local botDist = nearest(bot)
	local function inBase(creep)
		return PushRules.GatherOwnBase({
			heroesNear = heroesNear,
			enemyTowers = #enemyTowers,
			creepDist = nearest(creep),
			botDist = botDist,
		})
	end
	local atOwnBase =
		PushRules.GatherOwnBase({ heroesNear = heroesNear, enemyTowers = #enemyTowers, botDist = botDist })
	if target ~= nil and Fu.IsValid(target) and Fu.CanBeAttacked(target) then
		return inBase(target) and target or nil, atOwnBase
	end
	local pick = nil
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(bot:GetAttackRange() + 300, 1600), true) or {}) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and (pick == nil or creep:GetHealth() < pick:GetHealth())
			and not Push.GatherCreepProtected(creep, bannerLocs)
			and inBase(creep)
		then
			pick = creep
		end
	end
	return pick, atOwnBase
end
-- A function giving a unit's distance to the nearest of our standing T3s, barracks, T4s and Ancient (math.huge when
-- none stands): what PushRules.GatherOwnBase counts as our base.
function Push.OwnBaseNearest()
	local team = GetTeam()
	local buildings = {}
	for _, id in ipairs({ Tower.Top3, Tower.Mid3, Tower.Bot3, Tower.Base1, Tower.Base2 }) do
		local tower = GetTower(team, id)
		if Utils.IsValidBuilding(tower) then
			buildings[#buildings + 1] = tower
		end
	end
	for _, id in ipairs({
		Barracks.TopMelee,
		Barracks.TopRanged,
		Barracks.MidMelee,
		Barracks.MidRanged,
		Barracks.BotMelee,
		Barracks.BotRanged,
	}) do
		local rax = GetBarracks(team, id)
		if Utils.IsValidBuilding(rax) then
			buildings[#buildings + 1] = rax
		end
	end
	local ancient = GetAncient(team)
	if Utils.IsValidBuilding(ancient) then
		buildings[#buildings + 1] = ancient
	end
	local function nearest(unit)
		local best = math.huge
		for _, building in ipairs(buildings) do
			best = math.min(best, GetUnitToUnitDistance(unit, building))
		end
		return best
	end
	return nearest
end
-- Enemy Roshan's Banners for the gather act (#12, live game on build 64496b0 t=4447-4497; game data
-- item_roshans_banner: lane creeps in its radius are damage immune). The banner list and the protected-creep test are
-- BannerGuard's (bots/lib/systems/banner_guard.lua, PR #401), loaded with pcall: a build without that module sees no
-- banner here (no list, nothing protected) and the gather act runs as before.
do
	local bannerOk, BannerGuardOptional = pcall(require, GetScriptDirectory() .. "/lib/systems/banner_guard")
	if not bannerOk or type(BannerGuardOptional) ~= "table" then
		BannerGuardOptional = nil
	end
	-- The enemy banners alive and their spots ({ x, y, r }, the same order), or two empty lists.
	function Push.GatherBanners(bot)
		if BannerGuardOptional == nil then
			return {}, {}
		end
		local ok, banners, locs = pcall(BannerGuardOptional.EnemyBanners, bot)
		if not ok or banners == nil or locs == nil then
			return {}, {}
		end
		return banners, locs
	end
	-- A creep an enemy banner makes damage immune (locs: Push.GatherBanners' spots).
	function Push.GatherCreepProtected(creep, locs)
		if BannerGuardOptional == nil or locs == nil or #locs == 0 then
			return false
		end
		local ok, protected = pcall(BannerGuardOptional.Protected, creep, locs)
		return ok and protected == true
	end
end
-- A unit's attack damage per second (attack damage over seconds per attack), 0 when the engine gives no number.
function Push.UnitAttackDps(unit)
	local ok, value = pcall(function()
		return unit:GetAttackDamage() / math.max(0.3, unit:GetSecondsPerAttack())
	end)
	return ok and type(value) == "number" and value > 0 and value or 0
end
-- The enemy summon a gather act fights (PushRules.GatherAct summon; #12, live game on build 1c4f294 47:28: a Warlock
-- golem hit four of ours by the Dire outpost while the gather read only lane creeps). units: the bot's nearby enemy
-- creeps (GetNearbyCreeps, which holds summons: the push's wave-hit found the golem there, `target=warlock_golem`).
-- A summon: a unit that is not a hero, a lane creep (PushRules.IsLaneCreepName), a neutral, Roshan, a Tormentor or a
-- banner (Fu.IsRoshan matches "roshans_banner" too), that can be attacked, passes keep (nil: any), and either hits
-- the bot or an allied hero within PushRules.GATHER_SUMMON_RANGE of it, or stands within that range of the bot (an
-- enemy unit's attack target may read nil; unverified). Returns the summon (one hitting the bot first, then the lowest
-- HP) and whether it hits the bot, or nil.
function Push.GatherSummon(bot, units, keep)
	local range = PushRules.GATHER_SUMMON_RANGE
	local best, bestOnMe = nil, false
	local team = bot:GetTeam()
	for _, unit in ipairs(units or {}) do
		if
			Fu.IsValid(unit)
			and unit:GetTeam() ~= TEAM_NEUTRAL
			and not PushRules.IsLaneCreepName(unit:GetUnitName())
			and not unit:IsHero()
			and not Fu.IsRoshan(unit)
			and not Fu.IsTormentor(unit)
			and Fu.CanBeAttacked(unit)
			and (keep == nil or keep(unit))
		then
			local attackTarget = unit:GetAttackTarget()
			local onMe = attackTarget == bot
			local onUs = onMe
				or attackTarget ~= nil
					and Fu.IsValidHero(attackTarget)
					and attackTarget:GetTeam() == team
					and GetUnitToUnitDistance(bot, attackTarget) <= range
			if
				(onUs or GetUnitToUnitDistance(bot, unit) <= range)
				and (best == nil or onMe and not bestOnMe or onMe == bestOnMe and unit:GetHealth() < best:GetHealth())
			then
				best, bestOnMe = unit, onMe
			end
		end
	end
	return best, bestOnMe
end
-- A creep hit the gather act does not read as the wave's (PushRules.GatherRecentHit: no enemy lane creep within 1200): a
-- jungle camp hits the bot, or the wave's last creep died right after its hit. units: the act's nearby-creep list
-- (neutrals are in it). Line (5s per bot): [SHy-PUSH] gather-act-skip why=no-lane-creep where= by=<the neutral hitting
-- the bot, else the nearest one|-> byDist= onMe=<1: it hits the bot> hp= waited=. byDist=, not dist=: on a
-- gather-act-skip line dist= is the window target's distance (why=window-far).
function Push.NoteGatherCampHit(bot, where, units)
	local now = DotaTime()
	if now < (bot._gatherCampHitLogAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._gatherCampHitLogAt = now + 5
	local by, byDist, onMe = nil, -1, false
	for _, unit in ipairs(units or {}) do
		if Fu.IsValid(unit) and unit:GetTeam() == TEAM_NEUTRAL then
			local hits, dist = unit:GetAttackTarget() == bot, GetUnitToUnitDistance(bot, unit)
			if by == nil or hits and not onMe or hits == onMe and dist < byDist then
				by, byDist, onMe = unit, dist, hits
			end
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s gather-act-skip why=no-lane-creep where=%s by=%s byDist=%d onMe=%d hp=%.2f waited=%.1f",
			now,
			ShortHeroName(bot),
			tostring(where),
			by ~= nil and (string.gsub(by:GetUnitName(), "npc_dota_", "")) or "-",
			math.floor(byDist),
			onMe and 1 or 0,
			Fu.GetHP(bot),
			Push.GatherWaitAge(bot) or -1
		)
	)
end
function Push.GatherAct(bot, where, spot, windowTarget)
	-- Standing enemy towers near: the bot under one waits; a creep inside one's reach is not a target (a melee bot
	-- would walk under it).
	local towers, underTower = {}, false
	for _, tower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
		if IsStandingTower(tower) then
			local reach = TowerReach(bot, tower) + 100
			towers[#towers + 1] = { tower = tower, reach = reach }
			if GetUnitToUnitDistance(bot, tower) <= reach then
				underTower = true
			end
		end
	end
	local function outsideTowers(creep)
		for _, entry in ipairs(towers) do
			if GetUnitToUnitDistance(creep, entry.tower) <= entry.reach then
				return false
			end
		end
		return true
	end
	-- Enemy banners: a creep one protects is never the target (PushRules.GatherAct banner).
	local banners, bannerLocs = Push.GatherBanners(bot)
	-- The creep this bot hit last (PushRules.GatherAct latched, game 107 fix A.4) stays its target until it dies, leaves,
	-- walks into a tower's reach, a banner protects it or PushRules.GATHER_LATCH_MAX runs out. Line: gather-latch-end
	-- (Push.EndGatherLatch).
	local latchUnit = nil
	local latch = bot._gatherCreepLatch
	if latch ~= nil then
		local unit, latchEnd = latch.unit, nil
		local latchNow = DotaTime()
		if unit == nil or unit:IsNull() or not unit:IsAlive() then
			latchEnd = "dead"
		elseif not unit:CanBeSeen() or GetUnitToUnitDistance(bot, unit) > PushRules.GATHER_LATCH_RANGE then
			latchEnd = "left"
		elseif not outsideTowers(unit) then
			latchEnd = "tower"
		elseif not Fu.CanBeAttacked(unit) then
			latchEnd = "closed"
		elseif Push.GatherCreepProtected(unit, bannerLocs) then
			latchEnd = "banner"
		elseif latchNow - (latch.start or latchNow) > PushRules.GATHER_LATCH_MAX then
			latchEnd = "timeout"
		elseif latchNow - (latch.lastAt or -999) > 1 then
			latchEnd = "lapsed"
		end
		if latchEnd ~= nil then
			Push.EndGatherLatch(bot, latchEnd)
		else
			latchUnit = unit
		end
	end
	local attackers, creepDps, target, protectedNear = 0, 0, nil, 0
	-- The wave near the bot, whoever it hits: a creep hit counts as the wave's only with one here
	-- (PushRules.GatherRecentHit).
	local laneCreeps = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1200, true) or {}) do
		local valid = Fu.IsValid(creep)
		local protected = valid and Push.GatherCreepProtected(creep, bannerLocs)
		if valid then
			laneCreeps = laneCreeps + 1
		end
		if protected then
			protectedNear = protectedNear + 1
		end
		if valid and creep:GetAttackTarget() == bot then
			attackers = attackers + 1
			local okDps, value = pcall(function()
				return creep:GetAttackDamage() / math.max(0.5, creep:GetSecondsPerAttack())
			end)
			creepDps = creepDps + (okDps and type(value) == "number" and value or 0)
			if
				not protected
				and Fu.CanBeAttacked(creep)
				and outsideTowers(creep)
				and (target == nil or creep:GetHealth() < target:GetHealth())
			then
				target = creep
			end
		end
	end
	-- An enemy summon on us (PushRules.GatherAct summon, Push.GatherSummon): outside every enemy tower's reach and not
	-- under a banner. One hitting the bot counts as an attacker and its hits go into toDie; a bot hit by a creep with no
	-- lane creep on it and the summon in the summon's attack range + 200 counts it as on the bot too (its attack target
	-- may read nil). summonKill: seconds the bot and its allies within PushRules.GATHER_SUMMON_ALLY_RANGE of the summon
	-- need for it, after its armour (GetActualIncomingDamage on the summon).
	local nearCreeps = bot:GetNearbyCreeps(1200, true)
	local summon, summonOnMe = Push.GatherSummon(bot, nearCreeps, function(unit)
		return outsideTowers(unit) and not Push.GatherCreepProtected(unit, bannerLocs)
	end)
	local summonKill = nil
	if summon ~= nil then
		if
			not summonOnMe
			and attackers == 0
			and bot:WasRecentlyDamagedByCreep(1.0)
			and GetUnitToUnitDistance(bot, summon) <= summon:GetAttackRange() + 200
		then
			summonOnMe = true
		end
		if summonOnMe then
			attackers = attackers + 1
			creepDps = creepDps + Push.UnitAttackDps(summon)
		end
		local groupDps = Push.UnitAttackDps(bot)
		for _, ally in ipairs(bot:GetNearbyHeroes(1600, false, BotMode.None) or {}) do
			if
				ally ~= bot
				and Fu.IsValidHero(ally)
				and GetUnitToUnitDistance(ally, summon) <= PushRules.GATHER_SUMMON_ALLY_RANGE
			then
				groupDps = groupDps + Push.UnitAttackDps(ally)
			end
		end
		local okDealt, dealt = pcall(function()
			return summon:GetActualIncomingDamage(groupDps, DAMAGE_TYPE_PHYSICAL)
		end)
		summonKill = PushRules.GatherSummonKillSeconds(
			summon:GetHealth(),
			okDealt and type(dealt) == "number" and dealt > 0 and dealt or groupDps
		)
	end
	-- Hit by a creep that no longer targets it (the push's old creep check): the wave in reach, never a jungle camp
	-- (PushRules.GatherRecentHit, game 246). Line: gather-act-skip why=no-lane-creep (Push.NoteGatherCampHit).
	local recentHit = attackers == 0 and where == "front" and bot:WasRecentlyDamagedByCreep(1.0)
	if PushRules.GatherRecentHit({ recentHit = recentHit, laneCreeps = laneCreeps }) then
		attackers = 1
	elseif recentHit then
		Push.NoteGatherCampHit(bot, where, nearCreeps)
	end
	if attackers > 0 and target == nil then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(bot:GetAttackRange() + 200, 1600), true) or {}) do
			if
				Fu.IsValid(creep)
				and Fu.CanBeAttacked(creep)
				and outsideTowers(creep)
				and not Push.GatherCreepProtected(creep, bannerLocs)
			then
				target = creep
				break
			end
		end
	end
	if latchUnit ~= nil then
		target = latchUnit
	end
	-- At our own base the wave is hit, not waited out (PushRules.GatherAct ownBase), and with no creep to hit there no
	-- wait runs (atOwnBase, #87 item 222).
	local ownBaseTarget, atOwnBase = Push.GatherOwnBaseTarget(bot, towers, target, bannerLocs)
	-- A wave near the bot that an enemy banner protects: the nearest such banner in reach and outside every enemy
	-- tower's reach is hit first (PushRules.GatherAct banner). bannerDist: the nearest enemy banner, for the line.
	local bannerUnit, bannerDist, bannerOwnBase, bannerHeroes = nil, nil, false, 0
	for i, banner in ipairs(banners) do
		if Fu.IsValid(banner) then
			local dist = GetUnitToUnitDistance(bot, banner)
			if bannerDist == nil or dist < bannerDist then
				bannerDist = dist
			end
			if
				protectedNear > 0
				and PushRules.GatherBannerReach(dist, (bannerLocs[i] or {}).r)
				and outsideTowers(banner)
				and (bannerUnit == nil or dist < GetUnitToUnitDistance(bot, bannerUnit))
			then
				bannerUnit = banner
			end
		end
	end
	if bannerUnit ~= nil then
		-- Enemy heroes near the bot or at the banner leave it to the fight rules (PushRules.GatherAct bannerHeroes).
		bannerHeroes = #(bot:GetNearbyHeroes(1600, true, BotMode.None) or {})
			+ #Fu.GetLastSeenEnemiesNearLoc(bannerUnit:GetLocation(), 1000)
		-- Our base: the banner or the bot within PushRules.GATHER_OWN_BASE_RANGE of our T3s, barracks, T4s or Ancient.
		local nearest = Push.OwnBaseNearest()
		bannerOwnBase = PushRules.GatherOwnBase({
			heroesNear = bannerHeroes,
			enemyTowers = #towers,
			creepDist = nearest(bannerUnit),
			botDist = nearest(bot),
		})
	end
	local okIncoming, incoming = pcall(function()
		return bot:GetActualIncomingDamage(creepDps, DAMAGE_TYPE_PHYSICAL)
	end)
	local dps = okIncoming and type(incoming) == "number" and incoming or creepDps
	local toDie = bot:GetHealth() / math.max(1, dps)
	local camp = nil
	if where == "gather" and attackers == 0 then
		camp = Push.GatherCamp(bot, spot)
	end
	local now = DotaTime()
	local waitAge = Push.GatherWaitAge(bot)
	local spotHolding = Push.GatherSpotHolding(bot)
	-- In a base window (windowTarget: the window's T4 or the Ancient) only a no-target step-out keeps its spot past the
	-- 2s hold, so the T4 direct hit (Push.T4DirectHitThink, which waits while Push.GatherWaitHolding) resumes as before
	-- (game 107 fix A.4).
	if
		spotHolding
		and windowTarget ~= nil
		and not bot._gatherSpotHold.noTarget
		and (waitAge == nil or waitAge >= PushRules.GATHER_WAIT_HOLD)
	then
		spotHolding = false
	end
	if not spotHolding then
		bot._gatherSpotHold = nil
	end
	local act, why = PushRules.GatherAct({
		shrug = PushRules.GatherShrugs({
			gathering = where == "gather",
			towerHit = bot:WasRecentlyDamagedByTower(2.0),
			creeps = attackers,
			hp = Fu.GetHP(bot),
			toDie = toDie,
		}),
		waitAge = waitAge,
		heroesNear = #(bot:GetNearbyHeroes(1000, true, BotMode.None) or {}),
		creepsOnMe = attackers,
		underTower = underTower,
		hp = Fu.GetHP(bot),
		toDie = toDie,
		gathering = where == "gather",
		camp = camp ~= nil,
		noTarget = attackers > 0 and target == nil,
		spotHolding = spotHolding,
		-- No creep latch in a base window: the window's target comes first (game 107 fix A.4).
		latched = latchUnit ~= nil and windowTarget == nil,
		ownBase = ownBaseTarget ~= nil,
		atOwnBase = atOwnBase,
		banner = bannerUnit ~= nil,
		bannerOwnBase = bannerOwnBase,
		bannerHeroes = bannerHeroes,
		window = windowTarget ~= nil,
		summon = summon ~= nil,
		summonKill = summonKill,
		summonOnMe = summonOnMe,
		summonLatched = summon ~= nil and latchUnit == summon,
		switchGo = where == "front" and Push.GatherSwitchGo(bot),
	})
	-- A summon hit or step away (PushRules.GatherAct summon): the summon is the target, and the line names it.
	if why == "summon" then
		target = summon
	end
	local ownBase = why == "own-base"
	if ownBase or act == "banner" then
		-- A wait, its spot or its block from before ends here: the push's step no longer walks the bot off the wave.
		target = ownBase and ownBaseTarget or bannerUnit
		bot._gatherSpotHold = nil
		bot._gatherSpotBlockUntil = nil
	end
	if act == "creeps" and target == nil then
		act, why = "wait", "no-target"
	end
	if act ~= "creeps" and bot._gatherCreepLatch ~= nil then
		Push.EndGatherLatch(bot, why)
	end
	-- At our own base with no creep to hit (PushRules.GatherAct atOwnBase, #87 item 222): no wait, its spot, its block
	-- or its block-hold; the push's own step runs. Line (5s per bot): [SHy-PUSH] gather-act-skip why=own-base.
	-- The same for one or two creeps on a healthy pusher (PushRules.GatherShrugs, #87 item 95): why=shrug; and at the
	-- team's fresh switch T3 (Push.GatherSwitchGo, headless game 291): why=switch.
	if why == "own-base-step" or why == "shrug" or why == "switch" then
		bot._gatherSpotHold = nil
		bot._gatherSpotBlockUntil = nil
		bot._gatherWaitState = nil
		if now >= (bot._gatherOwnBaseLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._gatherOwnBaseLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s gather-act-skip why=%s where=%s attackers=%d toDie=%.1f hp=%.2f waited=%.1f spot=%s",
					now,
					ShortHeroName(bot),
					(why == "shrug" or why == "switch") and why or "own-base",
					where,
					attackers,
					math.min(toDie, 99),
					Fu.GetHP(bot),
					waitAge or -1,
					tostring(spotHolding)
				)
			)
		end
		return false
	end
	-- Every creep on the bot in a tower's reach: one spot out of their range, held while the wave is near it
	-- (PushRules.GatherSpotHold, game 106 fix A.5). Ended (wave-left, timeout): no new no-target step-out for
	-- PushRules.GATHER_SPOT_BLOCK seconds, the push's usual step runs. Lines: gather-spot-end why= held= creeps=
	-- (each end), gather-spot-skip why=block (5s).
	-- Game 107 fix A.4: every wait takes this spot when it starts and keeps it (the 2s hold included), and the hold ends
	-- into it; the block skips only a wait that is not under a tower or too hurt (PushRules.GatherSpotBlocks).
	-- Game 108 fix: during the block while creeps still press, stand at the last spot (why=block-hold) instead of
	-- returning false and letting PushThink walk back into the wave (15 STUCK near gather-act).
	-- Game 109 fix: timeout with creeps still near, and tower/low bypassing the block into a new 700 spot, both
	-- thrashed under towers (34 STUCK); reuse the last spot and keep block-hold while the wave or tower presses.
	-- Game 111 fix: after wave-left, act=nil let PushThink approach the tower and thrash (43 STUCK / 36 pacing).
	-- While the block runs near a tower or still pressed (PushRules.GatherBlockHold), force wait/block-hold.
	local nearTower = underTower or #towers > 0
	local blocked = now < (bot._gatherSpotBlockUntil or -999)
	-- why=none only: a hero near (why=heroes) still leaves the gather so the push's hero rules run.
	if
		act == nil
		and why == "none"
		and blocked
		and bot._gatherSpotLast ~= nil
		and PushRules.GatherBlockHold({ attackers = attackers, nearTower = nearTower })
	then
		act, why = "wait", "block-hold"
	end
	local spotLocation = nil
	if act == "wait" and why == "summon" then
		-- A summon on the bot that the group does not kill soon (PushRules.GatherAct summon): it follows, so a spot
		-- held out of its range never ends the hits. A fresh step toward our fountain every think keeps the bot moving
		-- off it; no spot hold, so the wait ends as soon as the summon leaves it.
		bot._gatherSpotHold = nil
		spotLocation = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 500)
	elseif act == "wait" then
		local spotHold = bot._gatherSpotHold
		if spotHold == nil and blocked and PushRules.GatherSpotBlocks(why) then
			-- Still pressed, finishing the 2s hold, or near a tower during the block: stand at the last spot
			-- (games 108 / 111). Open ground with nothing pressing may skip (gather-spot-skip).
			local keepBlockHold = why == "hold"
				or why == "spot"
				or why == "block-hold"
				or PushRules.GatherBlockHold({ attackers = attackers, nearTower = nearTower })
			if keepBlockHold then
				spotLocation = bot._gatherSpotLast or Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 700)
				why = "block-hold"
				if bot._gatherWaitState == nil then
					bot._gatherWaitState = { start = now }
				end
				bot._gatherWaitState.lastAt = now
			else
				bot._gatherWaitState = nil
				if now >= (bot._gatherSpotSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
					bot._gatherSpotSkipLogAt = now + 5
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s gather-spot-skip why=block left=%.1f attackers=%d hp=%.2f",
							now,
							ShortHeroName(bot),
							bot._gatherSpotBlockUntil - now,
							attackers,
							Fu.GetHP(bot)
						)
					)
				end
				return false
			end
		elseif spotHold == nil and blocked and bot._gatherSpotLast ~= nil and (why == "tower" or why == "low") then
			-- Tower/low used to bypass the block and open a new spot from wherever the bot stood (game 109).
			spotLocation = bot._gatherSpotLast
			why = "block-hold"
			if bot._gatherWaitState == nil then
				bot._gatherWaitState = { start = now }
			end
			bot._gatherWaitState.lastAt = now
		elseif spotHold == nil then
			spotHold = {
				start = now,
				movedAt = now,
				from = bot:GetLocation(),
				location = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 700),
			}
			bot._gatherSpotHold = spotHold
		end
		if spotHold ~= nil and spotLocation == nil then
			spotHold.lastAt = now
			if why == "no-target" then
				spotHold.noTarget = true
			end
			-- Still hit at the spot after PushRules.GATHER_SPOT_RENEW seconds: one spot 700 further back.
			if
				attackers > 0
				and now - (spotHold.movedAt or spotHold.start) > PushRules.GATHER_SPOT_RENEW
				and GetUnitToLocationDistance(bot, spotHold.location) <= 150
			then
				spotHold.from = bot:GetLocation()
				spotHold.location = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 700)
				spotHold.movedAt = now
			end
			-- The wave near where the bot was hit, near the bot, or near the spot (game 108: creeps under a tower
			-- left `from` within 1s while still pressing the bot).
			local creepsNearSpot = 0
			local range = PushRules.GATHER_SPOT_CREEP_RANGE
			for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
				if Fu.IsValid(creep) then
					if
						GetUnitToLocationDistance(creep, spotHold.from) <= range
						or GetUnitToUnitDistance(bot, creep) <= range
						or GetUnitToLocationDistance(creep, spotHold.location) <= range
					then
						creepsNearSpot = creepsNearSpot + 1
					end
				end
			end
			-- Another of our heroes at that wave (PushRules.GatherSpotHold allies).
			local alliesAtWave = 0
			for _, ally in ipairs(bot:GetNearbyHeroes(1600, false, BotMode.None) or {}) do
				if ally ~= bot and Fu.IsValidHero(ally) and GetUnitToLocationDistance(ally, spotHold.from) <= range then
					alliesAtWave = alliesAtWave + 1
				end
			end
			local hold, holdWhy = PushRules.GatherSpotHold({
				age = now - spotHold.start,
				creepsNearSpot = creepsNearSpot,
				creepsOnMe = attackers,
				hp = Fu.GetHP(bot),
				allies = alliesAtWave,
			})
			if not hold then
				bot._gatherSpotLast = spotHold.location
				bot._gatherSpotHold = nil
				-- Only block when the wave really left; still pressed: a new wait may start (game 108).
				if attackers == 0 then
					bot._gatherSpotBlockUntil = now + PushRules.GATHER_SPOT_BLOCK
				end
				if not Fu.IsMeepoClone(bot) then
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s gather-spot-end why=%s held=%.1f creeps=%d attackers=%d hp=%.2f",
							now,
							ShortHeroName(bot),
							holdWhy,
							now - spotHold.start,
							creepsNearSpot,
							attackers,
							Fu.GetHP(bot)
						)
					)
				end
				-- Back into the wave an ally fights (#87 item 95): no block, the push's own step runs.
				if holdWhy == "ally-fights" then
					bot._gatherSpotBlockUntil = nil
					bot._gatherWaitState = nil
					return false
				end
				-- Game 109/111: ending into PushThink while the wave presses, or near a tower, thrashes
				-- (ES t=993; game 111 approach/tower-step-out after wave-left). Stand at the last spot.
				if
					creepsNearSpot > 0
					or attackers > 0
					or PushRules.GatherBlockHold({ attackers = attackers, nearTower = nearTower })
				then
					spotLocation = bot._gatherSpotLast
					why = "block-hold"
					if bot._gatherWaitState == nil then
						bot._gatherWaitState = { start = now }
					end
					bot._gatherWaitState.lastAt = now
				else
					bot._gatherWaitState = nil
					return false
				end
			else
				spotLocation = spotHold.location
				bot._gatherSpotLast = spotLocation
			end
		end
	end
	-- A far wave in a base window (windowTarget: the window's T4 or the Ancient) is left: the push walks on to the
	-- target (PushRules.GatherActWindowSkip, game 103 31:51-32:16). Line: gather-act-skip why=window-far dist= (5s).
	local windowDist = windowTarget ~= nil and not windowTarget:IsNull() and GetUnitToUnitDistance(bot, windowTarget)
		or nil
	-- A wave at our own base is hit even in a base window (the window's target is across the map from it).
	if not ownBase and PushRules.GatherActWindowSkip(act, where, windowDist, why) then
		bot._gatherWaitState = nil
		if bot._gatherCreepLatch ~= nil then
			Push.EndGatherLatch(bot, "window-far")
		end
		if now >= (bot._gatherActSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._gatherActSkipLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s gather-act-skip why=window-far dist=%d target=%s attackers=%d hp=%.2f",
					now,
					ShortHeroName(bot),
					math.floor(windowDist),
					(string.gsub(windowTarget:GetUnitName(), "npc_dota_", "")),
					attackers,
					Fu.GetHP(bot)
				)
			)
		end
		return false
	end
	local acted = false
	if act == "creeps" then
		bot:Action_AttackUnit(target, true)
		-- The creep is kept as the target (latch) until it dies or leaves (game 107 fix A.4).
		local current = bot._gatherCreepLatch
		if windowTarget ~= nil and not ownBase then
			if current ~= nil then
				Push.EndGatherLatch(bot, "window")
			end
		elseif current == nil or current.unit ~= target then
			bot._gatherCreepLatch = { unit = target, start = now, lastAt = now }
		else
			current.lastAt = now
		end
		acted = true
	elseif act == "banner" then
		-- Push.GatherCreepLatched keeps PushThink asking again for 1s, so a bot no creep hits any more stays on it.
		bot:Action_AttackUnit(target, true)
		bot._gatherBannerAt = now
		acted = true
	elseif act == "wait" then
		-- One spot per wait episode (bot._gatherSpotHold, renewed only when still hit there: game 107 fix A.4).
		-- Already at the spot: stand still (game 111: re-issuing a long MoveToLocation while spotDist~50 printed
		-- pacing STUCK with path>>moved during wait/spot).
		local waitLoc = spotLocation or Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 700)
		if GetUnitToLocationDistance(bot, waitLoc) <= 100 then
			bot:Action_MoveToLocation(bot:GetLocation())
		else
			bot:Action_MoveToLocation(waitLoc)
		end
		acted = true
	elseif act == "camp" then
		acted = Push.GatherCampThink(bot, camp)
		if not acted then
			why = "camp-empty"
		end
	end
	if acted then
		Push.NoteOrder(bot, "gather:" .. tostring(why))
	end
	-- The wait episode (PushRules.GatherAct waitAge): starts on the first wait, ends on any other answer.
	if act == "wait" then
		local state = bot._gatherWaitState
		if waitAge == nil or state == nil then
			state = { start = now }
			bot._gatherWaitState = state
		end
		state.lastAt = now
	else
		bot._gatherWaitState = nil
	end
	local logKey = tostring(act) .. "|" .. tostring(why)
	if
		act ~= nil
		and (bot._gatherActKey ~= logKey and now >= (bot._gatherActLogAt or -999) - 4 or now >= (bot._gatherActLogAt or -999))
		and not Fu.IsMeepoClone(bot)
	then
		bot._gatherActKey, bot._gatherActLogAt = logKey, now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s gather-act act=%s why=%s where=%s attackers=%d toDie=%.1f hp=%.2f camp=%s waited=%.1f target=%s spotDist=%s banner=%s protected=%d inBanner=%d summon=%s kill=%s",
				now,
				ShortHeroName(bot),
				act,
				why,
				where,
				attackers,
				math.min(toDie, 99),
				Fu.GetHP(bot),
				camp ~= nil and camp.key or "-",
				waitAge or -1,
				(act == "creeps" or act == "banner" or why == "summon")
						and target ~= nil
						and (string.gsub(target:GetUnitName(), "npc_dota_", ""))
					or "-",
				spotLocation ~= nil and tostring(math.floor(GetUnitToLocationDistance(bot, spotLocation))) or "-",
				bannerDist ~= nil and tostring(math.floor(bannerDist)) or "-",
				protectedNear,
				act == "creeps" and Push.GatherCreepProtected(target, bannerLocs) and 1 or 0,
				summon ~= nil and (string.gsub(summon:GetUnitName(), "npc_dota_", "")) or "-",
				summonKill ~= nil and summonKill < 99 and string.format("%.1f", summonKill) or "-"
			)
		)
	end
	return acted
end

function Push.TryClearingOtherLaneHighGround(bot, location)
	local gameState = getGameState()
	local unitState = getUnitState()
	local enemyBuildings = unitState.enemyBuildings
	local function isTargetable(building)
		return Fu.IsValidBuilding(building) and Fu.CanBeAttacked(building) and not Push.HasBackdoorProtect(building)
	end
	local nearestBarracks = nil
	local nearestDistance = math.huge
	for _, building in ipairs(enemyBuildings) do
		if
			isTargetable(building)
			and (
				building == GetBarracks(gameState.enemyTeam, Barracks.TopMelee)
				or building == GetBarracks(gameState.enemyTeam, Barracks.TopRanged)
				or building == GetBarracks(gameState.enemyTeam, Barracks.MidMelee)
				or building == GetBarracks(gameState.enemyTeam, Barracks.MidRanged)
				or building == GetBarracks(gameState.enemyTeam, Barracks.BotMelee)
				or building == GetBarracks(gameState.enemyTeam, Barracks.BotRanged)
			)
		then
			local distance = GetUnitToLocationDistance(building, location)
			if distance < nearestDistance then
				nearestBarracks = building
				nearestDistance = distance
			end
		end
	end
	if nearestBarracks then
		return nearestBarracks
	end
	local nearestTier3Tower = nil
	nearestDistance = math.huge
	for _, building in ipairs(enemyBuildings) do
		if
			isTargetable(building)
			and (
				building == GetTower(gameState.enemyTeam, Tower.Top3)
				or building == GetTower(gameState.enemyTeam, Tower.Mid3)
				or building == GetTower(gameState.enemyTeam, Tower.Bot3)
			)
		then
			local distance = GetUnitToLocationDistance(building, location)
			if distance < nearestDistance then
				nearestTier3Tower = building
				nearestDistance = distance
			end
		end
	end
	if nearestTier3Tower then
		return nearestTier3Tower
	end
	return nil
end
function Push.CanBeAttacked(unit)
	return not not unit and unit:CanBeSeen() and not unit:IsInvulnerable()
end
function Push.IsInDangerWithinTower(unit, threshold, seconds)
	local unitState = getUnitState()
	local incomingDamage = 0
	for _, enemyHero in ipairs(unitState.enemyHeroes) do
		if
			Fu.IsValid(enemyHero)
			and Fu.IsInRange(unit, enemyHero, 1600)
			and (enemyHero:GetAttackTarget() == unit or Fu.IsChasingTarget(enemyHero, unit))
		then
			incomingDamage = incomingDamage
				+ unit:GetActualIncomingDamage(
					-- Attacks per second: 1 / GetSecondsPerAttack() (GetAttackSpeed() is a multiplier; cursor review
					-- fix A.9). No caller at the moment.
					enemyHero:GetAttackDamage() / math.max(0.2, enemyHero:GetSecondsPerAttack() or 1) * seconds,
					DamageType.Physical
				)
		end
	end
	return incomingDamage / unit:GetHealth() * 1.2 > threshold
end
function Push.ShouldWaitForImportantItemsSpells(bot)
	return false
end
function Push.FindBestHGTarget(bot, maxDistance, targetLocation)
	local gameState = getGameState()
	local unitState = getUnitState()
	local function isBarracks(building)
		return stringIncludes(building:GetUnitName(), "rax")
	end
	local function isMelee(building)
		return stringIncludes(building:GetUnitName(), "melee")
	end
	local function isRanged(building)
		return PushRules.IsRangedBarracksName(building:GetUnitName())
	end
	local function isTier3Tower(building)
		return building == GetTower(gameState.enemyTeam, Tower.Top3)
			or building == GetTower(gameState.enemyTeam, Tower.Mid3)
			or building == GetTower(gameState.enemyTeam, Tower.Bot3)
	end
	local function isBaseTower(building)
		return building == GetTower(gameState.enemyTeam, Tower.Base1)
			or building == GetTower(gameState.enemyTeam, Tower.Base2)
	end
	local meleeBarracks = nil
	local meleeDistance = math.huge
	local rangedBarracks = nil
	local rangedDistance = math.huge
	local tier3Tower = nil
	local tier3Distance = math.huge
	local baseTower = nil
	local baseDistance = math.huge
	local otherBuilding = nil
	local otherDistance = math.huge
	for _, building in ipairs(unitState.enemyBuildings) do
		if Fu.IsValidBuilding(building) and Fu.CanBeAttacked(building) and not Push.HasBackdoorProtect(building) then
			local distance = GetUnitToUnitDistance(bot, building)
			if distance <= maxDistance then
				local targetDistance = targetLocation and GetUnitToLocationDistance(building, targetLocation) or 0
				if isBarracks(building) then
					if isMelee(building) then
						if
							distance < meleeDistance
							or distance == meleeDistance
								and targetDistance < (meleeBarracks and GetUnitToLocationDistance(
									meleeBarracks,
									targetLocation
								) or targetDistance)
						then
							meleeBarracks = building
							meleeDistance = distance
						end
					elseif isRanged(building) then
						if
							distance < rangedDistance
							or distance == rangedDistance
								and targetDistance < (rangedBarracks and GetUnitToLocationDistance(
									rangedBarracks,
									targetLocation
								) or targetDistance)
						then
							rangedBarracks = building
							rangedDistance = distance
						end
					end
				elseif isTier3Tower(building) then
					if
						distance < tier3Distance
						or distance == tier3Distance
							and targetDistance < (tier3Tower and GetUnitToLocationDistance(tier3Tower, targetLocation) or targetDistance)
					then
						tier3Tower = building
						tier3Distance = distance
					end
				elseif isBaseTower(building) then
					if
						distance < baseDistance
						or distance == baseDistance
							and targetDistance < (baseTower and GetUnitToLocationDistance(baseTower, targetLocation) or targetDistance)
					then
						baseTower = building
						baseDistance = distance
					end
				else
					if
						distance < otherDistance
						or distance == otherDistance
							and targetDistance < (otherBuilding and GetUnitToLocationDistance(
								otherBuilding,
								targetLocation
							) or targetDistance)
					then
						otherBuilding = building
						otherDistance = distance
					end
				end
			end
		end
	end
	return meleeBarracks or rangedBarracks or tier3Tower or otherBuilding
end
-- Lanes our creeps press (#12, PushRules.LaneUnderPressure): the lane's next target is their T3 or deeper and our
-- lane front, with 2+ of our lane creeps within 1000 of it, stands within 1500 of that target. Per team, every 2s.
-- Returns the count and a "top,mid" style list for the logs.
local pressureByTeam = {}
function Push.CreepPressureLanes()
	local team = GetTeam()
	local cached = pressureByTeam[team]
	if cached ~= nil and DotaTime() - cached.at < 2 then
		return cached.count, cached.names
	end
	local creeps = GetUnitList(UnitType.AlliedCreeps) or {}
	local count, names = 0, {}
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local tier = Push.GetLaneBuildingTier(lane)
		local target = tier >= 3 and getLaneTargetBuilding(lane) or nil
		if target ~= nil then
			local front = GetLaneFrontLocation(team, lane, 0)
			local atFront = 0
			for _, creep in ipairs(creeps) do
				if
					creep ~= nil
					and not creep:IsNull()
					and creep:IsAlive()
					and creep:IsCreep()
					and GetUnitToLocationDistance(creep, front) <= 1000
				then
					atFront = atFront + 1
					if atFront >= 2 then
						break
					end
				end
			end
			if PushRules.LaneUnderPressure(tier, GetUnitToLocationDistance(target, front), atFront) then
				count = count + 1
				names[#names + 1] = lane == Lane.Top and "top" or (lane == Lane.Mid and "mid" or "bot")
			end
		end
	end
	local list = #names > 0 and table.concat(names, ",") or "-"
	pressureByTeam[team] = { at = DotaTime(), count = count, names = list }
	return count, list
end
-- Roshan first (#12, PushRules.RoshanFirst, maintainer 2026-11-22): every enemy alive, their base open, Roshan up,
-- no advantage window and our base not hit: the Aegis before the high ground. Read by mode_roshan_generic.lua.
-- Per team, every 1s; one [SHy-ROSH] aegis-first line when it turns on or off.
local roshanFirstByTeam = {}
function Push.RoshanFirstState(bot)
	local team = GetTeam()
	local state = roshanFirstByTeam[team]
	if state ~= nil and DotaTime() - state.at < 1 then
		return state.on, state.why, state.pressure
	end
	local gameState = getGlobalGameState()
	refreshThreatState(team)
	local adv = ReadAdvantage(gameState, bot)
	local baseOpen = false
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		if Push.GetLaneBuildingTier(lane) >= 3 then
			baseOpen = true
			break
		end
	end
	local _, ahead = AncientOpenAndAhead(gameState)
	local pressure, pressureNames = Push.CreepPressureLanes()
	local baseHeroes = baseThreat.heroes or 0
	local on, why = PushRules.RoshanFirst({
		enemiesAlive = gameState.aliveEnemyCount or 0,
		enemyPlayers = #GetTeamPlayers(GetOpposingTeam()),
		alliesAlive = gameState.aliveAllyCount or 0,
		baseOpen = baseOpen,
		roshAlive = Fu.IsRoshanAlive(),
		ourAegis = gameState.hasAegis == true,
		advantage = adv.desire ~= nil and not adv.holdDropped and not gameState.isLaningPhase,
		baseThreat = baseHeroes >= 1 or Utils.BaseUnderCreeps(bot),
		ahead = ahead,
		pressureLanes = pressure,
	})
	local was = state ~= nil and state.on or false
	if on ~= was then
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s aegis-first %s why=%s alive=%d/%d baseOpen=%s ahead=%s pressure=%s",
				DotaTime(),
				team == TEAM_DIRE and "dire" or "radiant",
				on and "on" or "off",
				why,
				gameState.aliveAllyCount or 0,
				gameState.aliveEnemyCount or 0,
				tostring(baseOpen),
				tostring(ahead),
				pressureNames
			)
		)
	end
	roshanFirstByTeam[team] = { at = DotaTime(), on = on, why = why, pressure = pressure }
	return on, why, pressure
end
return Push
