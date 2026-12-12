-- Enemy Roshan's Banners for the defend and push wave picks (#400; the rules and the game data are in
-- wave_clear_rules.lua, WaveClearRules.InBanner / BannerHit). The banner is matched by name as special_units.lua does
-- ("roshans_banner").
-- [SHy-BANNER] t= <hero> seen-enemy at= dist= hp= maxHp= radius= radiusFrom=maxHp|default creep= creepMods= : once per
-- banner (per spot and 2-minute window), a probe of the immune creep's modifier names for the next game.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local WaveClearRules = require(GetScriptDirectory() .. "/lib/systems/wave_clear_rules")

local BannerGuard = {}

-- Read again at most every half second per team (a dead banner is dropped on every use).
local LIST_SECONDS = 0.5
local cache = { at = -999, team = nil, list = {}, radius = {} }
local probed = {}

local function IsAlive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end

-- The modifier names of one unit, "a,b,c" (GetModifierName counts from 0).
local function ModifierNames(unit)
	local names = {}
	local ok, count = pcall(unit.NumModifiers, unit)
	for i = 0, (ok and count or 0) - 1 do
		local okName, name = pcall(unit.GetModifierName, unit, i)
		if okName and name ~= nil and name ~= "" then
			names[#names + 1] = name
		end
	end
	return #names > 0 and table.concat(names, ",") or "-"
end

-- The banner's radius from its max health (WaveClearRules.BannerRadius), and where it came from.
local function ReadRadius(banner)
	local ok, maxHp = pcall(banner.GetMaxHealth, banner)
	return WaveClearRules.BannerRadius(ok and maxHp or nil)
end

function BannerGuard.Probe(bot, banner, radius, radiusFrom)
	local loc = banner:GetLocation()
	local key = string.format("%d,%d,%d", math.floor(loc.x / 50), math.floor(loc.y / 50), math.floor(DotaTime() / 120))
	if probed[key] then
		return
	end
	probed[key] = true
	local creep = nil
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if creep == nil and IsAlive(unit) and GetUnitToLocationDistance(unit, loc) <= radius then
			creep = unit
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-BANNER] t=%.0f %s seen-enemy at=%.0f,%.0f dist=%d hp=%d maxHp=%d radius=%d radiusFrom=%s creep=%s creepMods=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			loc.x,
			loc.y,
			math.floor(GetUnitToUnitDistance(bot, banner)),
			banner:GetHealth(),
			banner:GetMaxHealth(),
			radius,
			radiusFrom,
			creep ~= nil and (string.gsub(creep:GetUnitName() or "?", "^npc_dota_", "")) or "-",
			creep ~= nil and ModifierNames(creep) or "-"
		)
	)
end

-- The enemy banners alive now, and their spots with their radius ({ x, y, r }).
function BannerGuard.EnemyBanners(bot)
	local now = DotaTime()
	local team = bot:GetTeam()
	if cache.team ~= team or now - cache.at >= LIST_SECONDS or now < cache.at then
		local list = {}
		for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
			if IsAlive(unit) and string.find(unit:GetUnitName() or "", "roshans_banner", 1, true) then
				list[#list + 1] = unit
			end
		end
		local radius = {}
		for i, banner in ipairs(list) do
			local r, from = ReadRadius(banner)
			radius[i] = r
			BannerGuard.Probe(bot, banner, r, from)
		end
		cache = { at = now, team = team, list = list, radius = radius }
	end
	local alive, locs = {}, {}
	for i, banner in ipairs(cache.list) do
		if IsAlive(banner) then
			local loc = banner:GetLocation()
			alive[#alive + 1] = banner
			locs[#locs + 1] = { x = loc.x, y = loc.y, r = cache.radius[i] }
		end
	end
	return alive, locs
end

-- A creep a banner makes damage immune (any non-hero unit in its radius).
function BannerGuard.Protected(unit, locs)
	if unit == nil or #(locs or {}) == 0 or unit:IsHero() then
		return false
	end
	return WaveClearRules.InBanner(unit:GetLocation(), locs)
end

-- The nearest banner the bot should hit first (WaveClearRules.BannerHit), and its distance; nil when none.
function BannerGuard.BannerToHit(bot, banners)
	local best, bestDist = nil, math.huge
	for _, banner in ipairs(banners or {}) do
		if Fu.IsValid(banner) then
			local loc = banner:GetLocation()
			local dist = GetUnitToUnitDistance(bot, banner)
			local ok = WaveClearRules.BannerHit({
				dist = dist,
				attackRange = bot:GetAttackRange(),
				heroesNear = #Fu.GetLastSeenEnemiesNearLoc(loc, WaveClearRules.BANNER_HERO_RADIUS),
				allies = #Fu.GetAlliesNearLoc(loc, WaveClearRules.BANNER_SIDE_RADIUS),
				enemies = #Fu.GetLastSeenEnemiesNearLoc(loc, WaveClearRules.BANNER_SIDE_RADIUS),
			})
			if ok and dist < bestDist then
				best, bestDist = banner, dist
			end
		end
	end
	return best, best ~= nil and bestDist or nil
end

-- The nearest enemy lane creep within radius of the bot that no banner protects, and how many protected ones there were.
function BannerGuard.FreeCreep(bot, locs, radius)
	local best, bestDist, protected = nil, math.huge, 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(radius, 1600), true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			if BannerGuard.Protected(creep, locs) then
				protected = protected + 1
			else
				local d = GetUnitToUnitDistance(bot, creep)
				if d < bestDist then
					best, bestDist = creep, d
				end
			end
		end
	end
	return best, protected
end

return BannerGuard
