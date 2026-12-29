-- Laning: step out of a two-hero kill lane (#448). The rules are in lane_burst_rules.lua
-- (tests/test_lane_burst_rules.lua); this is the API side, called first in the laning Think (mode_laning_generic.lua).
-- With two or more visible enemy heroes within RADIUS, their burst is the engine's own estimate
-- (GetEstimatedDamageToTarget(true, bot, DURATION, DAMAGE_TYPE_ALL): currently available abilities and attacks over
-- DURATION) summed over them. When the bot's HP is below that times LEAVE_FACTOR it walks to the stand-off spot
-- (STANDOFF_DIST from the nearest of them, back along our lane; the straight line toward our fountain only off the lane)
-- or, under TOWER_HP, behind our lane T1, and gives no
-- last-hit / harass orders until the rule lets it back. Not at 60%+ HP (SAFE_SHARE) unless 2+ of them attack it or it is
-- disabled (maintainer, live game 180: a harass hit is not a kill lane; burst-check reads skip=share then).
-- [SHy-LANE] t= <hero> burst-back hp= share= burst= heroes= names=<hero>:<damage>,... chain= to=standoff|tower why=
--   spot=x,y laneDist= aim=lane|tower|line|wave   once per start (laneDist: the spot's distance from the lane path;
--   chain: seconds of ready disables added to the burst window, game 189; aim=wave: by our wave at our tower)
-- [SHy-LANE] t= <hero> burst-back-end why=heroes|hp|safe|cap secs= hp= burst= heroes=
--   once per end
-- [SHy-LANE] t= <hero> burst-check hp= share= burst= heroes= names= chain= skip=share|-
--   diagnostic, while no step out runs and 2+ heroes are near: at most every CHECK_GAP s per bot (to read the estimate
--   against the deaths that follow)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_burst_rules")
local EnemySpells = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")

local X = {}

local CHECK_GAP = 5
-- A new move order only when the spot moved this much, or after ORDER_GAP s.
local SPOT_SHIFT = 100
local ORDER_GAP = 0.5
-- At the spot: no order within this of it.
local ARRIVE = 80
-- The laning phase this rule is for (the laning mode can run past it).
local LANE_END = 10 * 60
-- Behind our tower by this much (toward our fountain).
local TOWER_BACK = 300

local function shortName(unit)
	return (string.gsub(unit:GetUnitName() or "", "npc_dota_hero_", ""))
end

local function estimate(enemy, bot, window)
	local ok, damage = pcall(function()
		return enemy:GetEstimatedDamageToTarget(true, bot, window, DAMAGE_TYPE_ALL)
	end)
	return (ok and type(damage) == "number") and damage or 0
end

local function threats(bot, radius)
	local list = {}
	for _, enemy in ipairs(Fu.GetNearbyHeroes(bot, radius or Rules.RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and enemy:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemy) then
			list[#list + 1] = { unit = enemy, damage = estimate(enemy, bot, Rules.DURATION) }
		end
	end
	return list
end

-- The chain read is kept this long per bot (six ability slots per enemy hero per read).
local CHAIN_GAP = 0.5
local ABILITY_SLOTS = 6

-- A ready disable's duration from the ability's own values, else the listed default (chain_rules.lua DISABLES and
-- Rules.CHAIN_EXTRA hold the key and the default). Visible heroes only: their cooldowns are what a player sees by
-- selecting them.
local function readyDisableSecs(enemy, ability, dist)
	local name = ability:GetName()
	local spec = Rules.CHAIN_EXTRA[name]
	if spec == nil then
		local entry = require(GetScriptDirectory() .. "/lib/systems/chain_rules").DISABLES[name]
		spec = entry ~= nil and entry.duration or nil
	end
	if spec == nil or ability:GetLevel() <= 0 then
		return 0
	end
	-- An enemy's cooldown is not read from its handle: it reads 0, and the engine refuses the call ("'CDOTABaseAbility_
	-- BotScript::GetCooldownTimeRemaining' called on an ability that is not a teammate!", every chain read of every bot
	-- with enemy heroes in sight; live game 236, maintainer: "the developer warning appear when enemies are out of fog").
	-- The team's own record of its casts says when it is on cooldown (EnemySpells.State: "cooldown"; never seen used it
	-- counts as ready, as the 0 read did).
	if EnemySpells.State(enemy:GetUnitName(), name, DotaTime()) == "cooldown" then
		return 0
	end
	if enemy:GetMana() < ability:GetManaCost() then
		return 0
	end
	if dist > (ability:GetCastRange() or 0) + Rules.CHAIN_RANGE_PAD then
		return 0
	end
	local value = ability:GetSpecialValueFloat(spec[1])
	if type(value) ~= "number" or value <= 0 then
		value = spec[2]
	end
	return value
end

-- The ready disables of the visible enemy heroes in units (handles) that reach the bot (readyDisableSecs):
-- { { hero = <player ID>, secs = <duration> }, ... }. Six ability slots per hero; no cache here (the callers keep one).
-- Also read by push.lua's behind-tower survive estimate (#325, PushRules.SurviveTime).
function X.ReadyDisables(bot, units)
	local ready = {}
	for _, enemy in ipairs(units or {}) do
		local dist = GetUnitToUnitDistance(bot, enemy)
		for slot = 0, ABILITY_SLOTS - 1 do
			local okAbility, ability = pcall(function()
				return enemy:GetAbilityInSlot(slot)
			end)
			if okAbility and ability ~= nil then
				local okSecs, secs = pcall(readyDisableSecs, enemy, ability, dist)
				if okSecs and secs > 0 then
					ready[#ready + 1] = { hero = enemy:GetPlayerID(), secs = secs }
				end
			end
		end
	end
	return ready
end

-- The chain seconds for the heroes in list (Rules.ChainSecs), read at most every CHAIN_GAP.
local function chainSecs(bot, list, now)
	local cache = bot._burstChain
	if cache ~= nil and now - cache.at < CHAIN_GAP then
		return cache.secs
	end
	local units = {}
	for _, entry in ipairs(list) do
		units[#units + 1] = entry.unit
	end
	local ready = X.ReadyDisables(bot, units)
	local secs = Rules.ChainSecs(ready)
	bot._burstChain = { at = now, secs = secs }
	return secs
end

-- The spot by our tower inside the bot's reach of our wave (Rules.TowerWaveSpot), or nil.
local function waveSpot(bot, ourT1, list)
	if ourT1 == nil or not Fu.IsValidBuilding(ourT1) or not ourT1:IsAlive() then
		return nil
	end
	local creeps = {}
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			local loc = creep:GetLocation()
			creeps[#creeps + 1] = { x = loc.x, y = loc.y }
		end
	end
	if #creeps == 0 then
		return nil
	end
	local threatList = {}
	for _, entry in ipairs(list) do
		local loc = entry.unit:GetLocation()
		threatList[#threatList + 1] =
			{ x = loc.x, y = loc.y, r = (entry.unit:GetAttackRange() or 0) + Rules.THREAT_PAD }
	end
	local towerLoc = ourT1:GetLocation()
	local reach = math.max(bot:GetAttackRange() - 30, 110)
	local point = Rules.TowerWaveSpot(creeps, { x = towerLoc.x, y = towerLoc.y }, threatList, reach)
	if point == nil then
		return nil
	end
	return Vector(point.x, point.y, towerLoc.z)
end

local function names(list)
	local parts = {}
	for _, entry in ipairs(list) do
		parts[#parts + 1] = string.format("%s:%d", shortName(entry.unit), math.floor(entry.damage))
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

local function nearestThreat(bot, list)
	local best, bestDist = nil, math.huge
	for _, entry in ipairs(list) do
		local dist = GetUnitToUnitDistance(bot, entry.unit)
		if dist < bestDist then
			best, bestDist = entry.unit, dist
		end
	end
	return best, bestDist
end

local function behindTower(ourT1, fountain)
	return Fu.GetXUnitsTowardsLocation2(ourT1:GetLocation(), fountain, TOWER_BACK)
end

-- The bot's lane: the laning mode's own (X.Think's lane), else the engine's assigned lane. Io's engine lane is not the
-- one she lanes in (games 306-318, Radiant pos 5 in the bottom lane: every `burst-back` of hers aimed `line` with
-- laneDist=5800-7150, the distance from the mid lane path, and her `lh-prep ... front=` read 7600 at the median against
-- 400-700 for every other laner), so her stand-off spot fell back to the straight line into our jungle (live game 177).
local function laneOf(bot)
	if bot._burstLane ~= nil then
		return true, bot._burstLane
	end
	return pcall(function()
		return bot:GetAssignedLane()
	end)
end

-- The spot back along the bot's lane, or nil and why ("tower": past our T1, "line": no lane answer / off the lane).
local function laneSpot(bot, threat, ourT1, fountain)
	local ok, lane = laneOf(bot)
	if not ok or (lane ~= LANE_TOP and lane ~= LANE_MID and lane ~= LANE_BOT) then
		return nil, "line"
	end
	local okAlong, threatAlong = pcall(GetAmountAlongLane, lane, threat:GetLocation())
	local okBot, botAlong = pcall(GetAmountAlongLane, lane, bot:GetLocation())
	if not okAlong or not okBot or threatAlong == nil or botAlong == nil then
		return nil, "line"
	end
	if (botAlong.distance or math.huge) > Rules.OFF_LANE then
		return nil, "line"
	end
	local start = threatAlong
	if (threatAlong.distance or math.huge) > Rules.OFF_LANE then
		start = botAlong
	end
	local function locAt(amount)
		return GetLocationAlongLane(lane, amount)
	end
	local okSign, sign = pcall(Rules.LaneSign, locAt, start.amount, fountain)
	if not okSign then
		return nil, "line"
	end
	local limit = nil
	if ourT1 ~= nil and Fu.IsValidBuilding(ourT1) and ourT1:IsAlive() then
		local okT1, towerAlong = pcall(GetAmountAlongLane, lane, ourT1:GetLocation())
		if okT1 and towerAlong ~= nil and (towerAlong.distance or math.huge) < Rules.OFF_LANE then
			limit = towerAlong.amount
		end
	end
	local okSpot, spot, at =
		pcall(Rules.LaneSpot, locAt, start.amount, sign, threat:GetLocation(), Rules.STANDOFF_DIST, limit)
	if not okSpot then
		return nil, "line"
	end
	if spot == nil and at == "tower" then
		return behindTower(ourT1, fountain), "tower"
	end
	if spot == nil then
		return nil, "line"
	end
	return spot, "lane"
end

-- The spot for this think, or nil (stand where it is: already farther than the stand-off from every threat), and the
-- aim (lane | tower | line).
local function spotFor(bot, to, ourT1, list, state)
	local fountain = Fu.GetTeamFountain()
	if to == "tower" then
		return behindTower(ourT1, fountain), "tower"
	end
	local nearest, dist = nearestThreat(bot, list)
	if nearest == nil then
		return state.spot, state.aim
	end
	if dist >= Rules.STANDOFF_DIST then
		return nil, state.aim
	end
	local spot, aim = laneSpot(bot, nearest, ourT1, fountain)
	if aim == "tower" then
		-- The stand-off lies past our T1 (the wave sits at the tower): by the wave inside the tower's cover instead.
		local byWave = waveSpot(bot, ourT1, list)
		if byWave ~= nil then
			return byWave, "wave"
		end
	end
	if spot ~= nil then
		return spot, aim
	end
	return Fu.GetXUnitsTowardsLocation2(nearest:GetLocation(), fountain, Rules.STANDOFF_DIST), "line"
end

-- The spot's distance from the lane path (-1: no answer), for the log.
local function laneDistOf(bot, spot)
	if spot == nil then
		return -1
	end
	local okLane, lane = laneOf(bot)
	if not okLane or lane == nil then
		return -1
	end
	local ok, along = pcall(GetAmountAlongLane, lane, spot)
	if ok and along ~= nil and along.distance ~= nil then
		return math.floor(along.distance)
	end
	return -1
end

-- ourT1: our tower of the bot's lane (may be nil or dead); lane: the laning mode's lane (nil: the engine's assigned one).
-- Returns true when a step out runs (the laning Think gives no other order this think).
function X.Think(bot, ourT1, lane)
	local now = DotaTime()
	bot._burstLane = lane
	local state = bot._burstBack
	if now > LANE_END and state == nil then
		return false
	end
	-- While out, count heroes as far as KEEP_RADIUS: the stand-off spot lies past RADIUS (game 173 flip-flop).
	local list = threats(bot, state ~= nil and Rules.KEEP_RADIUS or Rules.RADIUS)
	-- Two or more ready disables in reach: the burst over the whole chain (game 189 5:00).
	local chain = 0
	if #list >= Rules.MIN_HEROES then
		chain = chainSecs(bot, list, now)
		if chain > 0 then
			local window = Rules.Window(chain)
			for _, entry in ipairs(list) do
				entry.damage = estimate(entry.unit, bot, window)
			end
		end
	end
	local damages = {}
	for index, entry in ipairs(list) do
		damages[index] = entry.damage
	end
	local burst = Rules.Burst(damages)
	if state ~= nil then
		if #list < Rules.MIN_HEROES then
			state.fewSince = state.fewSince or now
		else
			state.fewSince = nil
		end
	end
	local hp = bot:GetHealth()
	local attackers = 0
	for _, entry in ipairs(list) do
		local okTarget, target = pcall(function()
			return entry.unit:GetAttackTarget()
		end)
		if okTarget and target == bot then
			attackers = attackers + 1
		end
	end
	local okDisabled, disabled = pcall(Fu.IsDisabled, bot)
	local act, why = Rules.Decide({
		active = state ~= nil,
		hp = hp,
		share = Fu.GetHP(bot),
		attackers = attackers,
		disabled = okDisabled and disabled == true,
		burst = burst,
		chain = chain,
		heroes = #list,
		since = state ~= nil and now - state.since or nil,
		fewFor = state ~= nil and state.fewSince ~= nil and now - state.fewSince or 0,
		sinceEnd = bot._burstBackEndAt ~= nil and now - bot._burstBackEndAt or nil,
	})
	if now > LANE_END and act ~= "end" then
		act, why = "end", "cap"
	end
	if act == "end" then
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s burst-back-end why=%s secs=%.1f hp=%d burst=%d heroes=%d",
				now,
				shortName(bot),
				why,
				now - state.since,
				math.floor(hp),
				math.floor(burst),
				#list
			)
		)
		bot._burstBack = nil
		bot._burstBackEndAt = now
		return false
	end
	if act == nil and state == nil then
		if #list >= Rules.MIN_HEROES and now >= (bot._burstCheckAt or -math.huge) then
			bot._burstCheckAt = now + CHECK_GAP
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s burst-check hp=%d share=%.2f burst=%d heroes=%d names=%s chain=%.1f skip=%s",
					now,
					shortName(bot),
					math.floor(hp),
					Fu.GetHP(bot),
					math.floor(burst),
					#list,
					names(list),
					chain,
					why or "-"
				)
			)
		end
		return false
	end
	local hasTower = ourT1 ~= nil and Fu.IsValidBuilding(ourT1) and ourT1:IsAlive()
	local to = Rules.To(Fu.GetHP(bot), hasTower)
	local spot, aim
	if act == "start" then
		state = { since = now }
		bot._burstBack = state
		spot, aim = spotFor(bot, to, ourT1, list, state)
		local shown = spot or bot:GetLocation()
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s burst-back hp=%d share=%.2f burst=%d heroes=%d names=%s chain=%.1f to=%s why=%s spot=%d,%d laneDist=%d aim=%s",
				now,
				shortName(bot),
				math.floor(hp),
				Fu.GetHP(bot),
				math.floor(burst),
				#list,
				names(list),
				chain,
				to,
				why,
				math.floor(shown.x),
				math.floor(shown.y),
				laneDistOf(bot, shown),
				tostring(aim or "here")
			)
		)
	else
		spot, aim = spotFor(bot, to, ourT1, list, state)
	end
	state.aim = aim
	state.to = to
	-- By the wave at our tower: the laning mode gives the last-hit orders while the bot stays within WAVE_LEASH of the
	-- spot (harass stays off while a step out runs: mode_laning_generic.lua SafeToHarassHero).
	if aim == "wave" and spot ~= nil and GetUnitToLocationDistance(bot, spot) <= Rules.WAVE_LEASH then
		state.spot = spot
		return false
	end
	if spot == nil or GetUnitToLocationDistance(bot, spot) <= ARRIVE then
		state.spot = spot or state.spot
		-- Standing out: an attack order from before (a creep in the wave) would walk it back in.
		local action = bot:GetCurrentActionType()
		if action == BOT_ACTION_TYPE_ATTACK or action == BOT_ACTION_TYPE_ATTACKMOVE then
			bot:Action_ClearActions(true)
		end
		return true
	end
	local shifted = state.orderSpot == nil or (state.orderSpot - spot):Length2D() > SPOT_SHIFT
	if shifted or now >= (state.orderAt or -math.huge) + ORDER_GAP then
		bot:Action_MoveToLocation(spot)
		state.orderSpot, state.orderAt = spot, now
	end
	state.spot = spot
	return true
end

return X
