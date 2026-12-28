-- The farm mode's enemy-half withdraw walk, routed around enemy heroes on the way (#12, live game 187 21:01; rules in
-- withdraw_route_rules.lua, tests/test_withdraw_route_rules.lua). mode_farm_generic.lua's Think asks Route.Next for the
-- point to walk to instead of walking straight at bot._farmWithdrawTo.
--   [SHy-FARM] t= <hero> withdraw-detour why=detour|ally|none hero= via=x,y kind= at=x,y to=x,y   when the choice changes
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/withdraw_route_rules")

local Route = {}

-- Seconds an enemy hero out of sight still counts at his last seen spot.
Route.SEEN_SECS = 5
-- Only enemy heroes within this of the bot are looked at.
Route.LOOK = 4000
-- The route is chosen again at most this often (seconds), or when the via is reached.
Route.RECHECK = 0.5
Route.ARRIVED = 300

local TOWER_IDS = {
	TOWER_TOP_1,
	TOWER_TOP_2,
	TOWER_TOP_3,
	TOWER_MID_1,
	TOWER_MID_2,
	TOWER_MID_3,
	TOWER_BOT_1,
	TOWER_BOT_2,
	TOWER_BOT_3,
}

local function ShortName(bot)
	return ((bot:GetUnitName() or "?"):gsub("npc_dota_hero_", ""))
end

local function Point(loc)
	return { x = loc.x, y = loc.y }
end

local function Enemies(bot)
	local out, seen = {}, {}
	local here = bot:GetLocation()
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToUnitDistance(bot, enemy) <= Route.LOOK
		then
			local name = (enemy:GetUnitName() or "?"):gsub("npc_dota_hero_", "")
			seen[name] = true
			local loc = enemy:GetLocation()
			out[#out + 1] = { x = loc.x, y = loc.y, name = name }
		end
	end
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local last = info ~= nil and info[1] or nil
			local name = (GetSelectedHeroName(pid) or "?"):gsub("npc_dota_hero_", "")
			if
				last ~= nil
				and last.location ~= nil
				and (last.time_since_seen or 99) <= Route.SEEN_SECS
				and not seen[name]
				and Fu.GetLocationToLocationDistance(here, last.location) <= Route.LOOK
			then
				out[#out + 1] = { x = last.location.x, y = last.location.y, name = name }
			end
		end
	end
	return out
end

local function Allies(bot)
	local out = {}
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not Fu.IsSuspiciousIllusion(ally) then
			local loc = ally:GetLocation()
			out[#out + 1] = { x = loc.x, y = loc.y, kind = "hero" }
		end
	end
	for _, towerId in ipairs(TOWER_IDS) do
		local tower = GetTower(GetTeam(), towerId)
		if tower ~= nil and tower:IsAlive() then
			local loc = tower:GetLocation()
			out[#out + 1] = { x = loc.x, y = loc.y, kind = "tower" }
		end
	end
	return out
end

-- Where the withdraw walk goes this think: a detour point, an ally, or the goal itself.
function Route.Next(bot, goal)
	local now = DotaTime()
	local state = bot._withdrawRoute
	if state ~= nil and state.goal == goal and now < state.until_ then
		if state.via == nil or GetUnitToLocationDistance(bot, state.via) > Route.ARRIVED then
			return state.via or goal
		end
	end
	local here = bot:GetLocation()
	local via, why, blocker, kind = Rules.Route(Point(here), Point(goal), Enemies(bot), Allies(bot))
	local viaVec = via ~= nil and Vector(via.x, via.y, here.z) or nil
	local key = why .. ":" .. (blocker and blocker.name or "-") .. ":" .. (kind or "-")
	if why ~= "clear" and (state == nil or state.key ~= key) then
		print(
			string.format(
				"[SHy-FARM] t=%.0f %s withdraw-detour why=%s hero=%s via=%s kind=%s at=%.0f,%.0f to=%.0f,%.0f",
				now,
				ShortName(bot),
				why,
				blocker and blocker.name or "-",
				via and string.format("%.0f,%.0f", via.x, via.y) or "-",
				kind or "-",
				here.x,
				here.y,
				goal.x,
				goal.y
			)
		)
	end
	bot._withdrawRoute = { goal = goal, via = viaVec, until_ = now + Route.RECHECK, key = key }
	return viaVec or goal
end

return Route
