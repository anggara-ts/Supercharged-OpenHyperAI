-- Laning: step out of a two-hero kill lane (#448). The rules are in lane_burst_rules.lua
-- (tests/test_lane_burst_rules.lua); this is the API side, called first in the laning Think (mode_laning_generic.lua).
-- With two or more visible enemy heroes within RADIUS, their burst is the engine's own estimate
-- (GetEstimatedDamageToTarget(true, bot, DURATION, DAMAGE_TYPE_ALL): currently available abilities and attacks over
-- DURATION) summed over them. When the bot's HP is below that times LEAVE_FACTOR it walks to the stand-off spot
-- (STANDOFF_DIST from the nearest of them, toward our fountain) or, under TOWER_HP, behind our lane T1, and gives no
-- last-hit / harass orders until the rule lets it back.
-- [SHy-LANE] t= <hero> burst-back hp= share= burst= heroes= names=<hero>:<damage>,... to=standoff|tower why=
--   once per start
-- [SHy-LANE] t= <hero> burst-back-end why=heroes|hp|cap secs= hp= burst= heroes=
--   once per end
-- [SHy-LANE] t= <hero> burst-check hp= share= burst= heroes= names=
--   diagnostic, while no step out runs and 2+ heroes are near: at most every CHECK_GAP s per bot (to read the estimate
--   against the deaths that follow)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_burst_rules")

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

local function threats(bot, radius)
	local list = {}
	for _, enemy in ipairs(Fu.GetNearbyHeroes(bot, radius or Rules.RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and enemy:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemy) then
			local ok, damage = pcall(function()
				return enemy:GetEstimatedDamageToTarget(true, bot, Rules.DURATION, DAMAGE_TYPE_ALL)
			end)
			list[#list + 1] = { unit = enemy, damage = (ok and type(damage) == "number") and damage or 0 }
		end
	end
	return list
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

-- The spot for this think, or nil (stand where it is: already farther than the stand-off from every threat).
local function spotFor(bot, to, ourT1, list, state)
	local fountain = Fu.GetTeamFountain()
	if to == "tower" then
		return Fu.GetXUnitsTowardsLocation2(ourT1:GetLocation(), fountain, TOWER_BACK)
	end
	local nearest, dist = nearestThreat(bot, list)
	if nearest == nil then
		return state.spot
	end
	if dist >= Rules.STANDOFF_DIST then
		return nil
	end
	return Fu.GetXUnitsTowardsLocation2(nearest:GetLocation(), fountain, Rules.STANDOFF_DIST)
end

-- ourT1: our tower of the bot's lane (may be nil or dead). Returns true when a step out runs (the laning Think gives no
-- other order this think).
function X.Think(bot, ourT1)
	local now = DotaTime()
	local state = bot._burstBack
	if now > LANE_END and state == nil then
		return false
	end
	-- While out, count heroes as far as KEEP_RADIUS: the stand-off spot lies past RADIUS (game 173 flip-flop).
	local list = threats(bot, state ~= nil and Rules.KEEP_RADIUS or Rules.RADIUS)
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
	local act, why = Rules.Decide({
		active = state ~= nil,
		hp = hp,
		burst = burst,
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
					"[SHy-LANE] t=%.0f %s burst-check hp=%d share=%.2f burst=%d heroes=%d names=%s",
					now,
					shortName(bot),
					math.floor(hp),
					Fu.GetHP(bot),
					math.floor(burst),
					#list,
					names(list)
				)
			)
		end
		return false
	end
	local hasTower = ourT1 ~= nil and Fu.IsValidBuilding(ourT1) and ourT1:IsAlive()
	local to = Rules.To(Fu.GetHP(bot), hasTower)
	if act == "start" then
		state = { since = now }
		bot._burstBack = state
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s burst-back hp=%d share=%.2f burst=%d heroes=%d names=%s to=%s why=%s",
				now,
				shortName(bot),
				math.floor(hp),
				Fu.GetHP(bot),
				math.floor(burst),
				#list,
				names(list),
				to,
				why
			)
		)
	end
	local spot = spotFor(bot, to, ourT1, list, state)
	state.to = to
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
