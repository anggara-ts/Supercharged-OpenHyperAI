-- Enemy Roshan's Banners for the defend and push wave picks (#400; the rules and the game data are in
-- wave_clear_rules.lua, WaveClearRules.InBanner / BannerHit). The banner is matched by name as special_units.lua does
-- ("roshans_banner").
-- [SHy-BANNER] t= <hero> seen-enemy at= dist= hp= maxHp= radius= radiusFrom=maxHp|default hits= hitsFrom=pips|health
-- creep= creepMods= : once per banner (per spot and 2-minute window), a probe of the immune creep's modifier names.
-- [SHy-BANNER] t= <hero> banner-hp from= to= drop= attacker=hero:<name>|creep|- : each drop of a banner's health this
-- team sees (a banner has a fixed number of hits, so this prints at most once per hit), to check the inferred 4 pips per
-- hero hit and 1 per creep hit (WaveClearRules.BANNER_HERO_HIT_PIPS).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local WaveClearRules = require(GetScriptDirectory() .. "/lib/systems/wave_clear_rules")

local BannerGuard = {}

-- Read again at most every half second per team (a dead banner is dropped on every use).
local LIST_SECONDS = 0.5
local cache = { at = -999, team = nil, entries = {} }
local probed = {}
-- The last health read of each banner spot, for banner-hp.
local lastHealth = {}

local function IsAlive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end

-- A unit's location, or nil when its handle is gone or the engine gives none (game 129 t=2823: a banner alive per
-- IsAlive returned no location, and DEFEND_TOWER_TOP_Think broke on it for Huskar and Bex).
local function Location(unit)
	if not IsAlive(unit) then
		return nil
	end
	local ok, loc = pcall(unit.GetLocation, unit)
	if ok and loc ~= nil and loc.x ~= nil and loc.y ~= nil then
		return loc
	end
	return nil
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
	local loc = Location(banner)
	if loc == nil then
		return
	end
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
			"[SHy-BANNER] t=%.0f %s seen-enemy at=%.0f,%.0f dist=%d hp=%d maxHp=%d radius=%d radiusFrom=%s hits=%s hitsFrom=%s creep=%s creepMods=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			loc.x,
			loc.y,
			math.floor(GetUnitToUnitDistance(bot, banner)),
			banner:GetHealth(),
			banner:GetMaxHealth(),
			radius,
			radiusFrom,
			tostring(WaveClearRules.BannerHits(banner:GetMaxHealth(), banner:GetMaxHealth()) or "-"),
			banner:GetMaxHealth() > 10 and "pips" or "health",
			creep ~= nil and (string.gsub(creep:GetUnitName() or "?", "^npc_dota_", "")) or "-",
			creep ~= nil and ModifierNames(creep) or "-"
		)
	)
end

-- Who hit the banner: one of our heroes attacking it, else one of our creeps attacking it, else "-".
local function Attacker(banner)
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if IsAlive(member) and member:GetAttackTarget() == banner then
			return "hero:" .. (string.gsub(member:GetUnitName(), "npc_dota_hero_", ""))
		end
	end
	for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if IsAlive(creep) and creep:GetAttackTarget() == banner then
			return "creep"
		end
	end
	return "-"
end

-- A drop of the banner's health since the last read of its spot: [SHy-BANNER] banner-hp (once per drop).
function BannerGuard.NoteHealth(bot, banner, loc)
	local ok, health = pcall(banner.GetHealth, banner)
	if not ok or type(health) ~= "number" then
		return
	end
	local key = string.format("%d,%d", math.floor(loc.x / 50), math.floor(loc.y / 50))
	local drop = WaveClearRules.BannerDrop(lastHealth[key], health)
	local from = lastHealth[key]
	lastHealth[key] = health
	if drop == nil then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-BANNER] t=%.0f %s banner-hp from=%d to=%d drop=%d attacker=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			from,
			health,
			drop,
			Attacker(banner)
		)
	)
end

-- The enemy banners alive now, and their spots with their radius ({ x, y, r }).
function BannerGuard.EnemyBanners(bot)
	local now = DotaTime()
	local team = bot:GetTeam()
	if cache.team ~= team or now - cache.at >= LIST_SECONDS or now < cache.at then
		-- One entry per banner with a location: the unit and its radius stay together.
		local entries = {}
		for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
			if Location(unit) ~= nil and string.find(unit:GetUnitName() or "", "roshans_banner", 1, true) then
				local r, from = ReadRadius(unit)
				entries[#entries + 1] = { unit = unit, r = r }
				BannerGuard.Probe(bot, unit, r, from)
			end
		end
		cache = { at = now, team = team, entries = entries }
	end
	-- alive[i] and locs[i] are the same banner; a banner that died or lost its location since the read is left out.
	local alive, locs = {}, {}
	for _, entry in ipairs(cache.entries) do
		local loc = Location(entry.unit)
		if loc ~= nil then
			alive[#alive + 1] = entry.unit
			locs[#locs + 1] = { x = loc.x, y = loc.y, r = entry.r }
			BannerGuard.NoteHealth(bot, entry.unit, loc)
		end
	end
	return alive, locs
end

-- A creep a banner makes damage immune (any non-hero unit in its radius).
function BannerGuard.Protected(unit, locs)
	if unit == nil or #(locs or {}) == 0 or unit:IsNull() or unit:IsHero() then
		return false
	end
	return WaveClearRules.InBanner(Location(unit), locs)
end

-- Which banners stand over the creeps the bot's step works on (#400, live game 138 t=4450: TA ended her banner hit
-- why=far and went back to the creeps it made immune). inWave[i] (locs[i] is banner i, as EnemyBanners gives them) is
-- true when the step's attack target or an enemy lane creep within 1600 of the bot stands in that banner's radius. The
-- creeps are not filtered by Fu.CanBeAttacked, which rejects modifier_fountain_glyph: game 138's banner probes at
-- t=4422 and t=4442 both read it on the immune creeps, 20 s apart (unverified whether it is the Glyph or comes with the
-- banner). For WaveClearRules.BannerReach "wave".
function BannerGuard.WaveInBanners(bot, locs, order, target)
	local inWave = {}
	local function Mark(unit)
		local loc = (unit ~= nil and not unit:IsNull() and not unit:IsHero()) and Location(unit) or nil
		if loc == nil then
			return
		end
		for i, spot in ipairs(locs or {}) do
			if WaveClearRules.InBanner(loc, { spot }) then
				inWave[i] = true
			end
		end
	end
	if order == "attack" then
		Mark(target)
	end
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		if Fu.IsValid(creep) then
			Mark(creep)
		end
	end
	return inWave
end

-- The nearest banner the bot should hit first (WaveClearRules.BannerHit), its distance and whether it is a finish (a
-- banner about to die, WaveClearRules.BannerFinish); nil when none. urgent: the bot's base rim needs it now (no finish
-- past the heroes). locs and inWave (optional, BannerGuard.WaveInBanners): banner i's spot and radius, and whether the
-- bot's wave stands in it (the longer reaches, WaveClearRules.BannerReach). shortReach: attack range + BANNER_REACH
-- only (no "wave" or "pull" reach). Returns best, dist, finish, then the nearest missed banner's why ("far", "heroes"),
-- the reach and its kind ("range", "wave", "pull"; for the miss when nothing is hit).
function BannerGuard.BannerToHit(bot, banners, urgent, locs, inWave, shortReach)
	local best, bestDist, bestFinish = nil, math.huge, false
	local bestReach, bestBy = nil, nil
	local missDist, missWhy, missReach, missBy = math.huge, nil, nil, nil
	local attackRange = bot:GetAttackRange()
	for i, banner in ipairs(banners or {}) do
		local loc = Fu.IsValid(banner) and Location(banner) or nil
		if loc ~= nil then
			local dist = GetUnitToUnitDistance(bot, banner)
			local hits = WaveClearRules.BannerHits(banner:GetHealth(), banner:GetMaxHealth())
			local finish = WaveClearRules.BannerFinish(hits, bot:GetSecondsPerAttack())
			local s = {
				dist = dist,
				attackRange = attackRange,
				radius = locs ~= nil and locs[i] ~= nil and locs[i].r or nil,
				protectedWave = not shortReach and inWave ~= nil and inWave[i] == true,
				hits = not shortReach and hits or nil,
				heroesNear = #Fu.GetLastSeenEnemiesNearLoc(loc, WaveClearRules.BANNER_HERO_RADIUS),
				allies = #Fu.GetAlliesNearLoc(loc, WaveClearRules.BANNER_SIDE_RADIUS),
				enemies = #Fu.GetLastSeenEnemiesNearLoc(loc, WaveClearRules.BANNER_SIDE_RADIUS),
				finish = finish,
				urgent = urgent,
			}
			local ok, why = WaveClearRules.BannerHit(s)
			local reach, by = WaveClearRules.BannerReach(s)
			if ok and dist < bestDist then
				best, bestDist, bestFinish, bestReach, bestBy = banner, dist, finish, reach, by
			elseif not ok and dist < missDist then
				missDist, missWhy, missReach, missBy = dist, why, reach, by
			end
		end
	end
	if best ~= nil then
		return best, bestDist, bestFinish, missWhy, bestReach, bestBy
	end
	return nil, nil, false, missWhy, missReach, missBy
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
