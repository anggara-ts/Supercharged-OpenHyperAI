-- Enemy-side contest ward spots and cover (#375; maintainer, 2026-12-29, Q15: "a support skips an enemy-side contest
-- ward spot when no ally is within 1800 and 3+ enemies are unseen, or enemies were seen near Roshan in the last 10 s").
-- ward.lua's NeedsCover exempts every contest spot (river banks by Roshan, lotus pools, recorded river spots) from
-- EnemySideCovered. Games 306-313: 2 of the 11 ward-trip deaths were at an enemy-side contest spot with no ally near:
-- game 307 t=1996 Techies at 2588,-1248; game 308 t=887 Io (sentry) at -1700,2728 while Dire stood at the Roshan pit.
-- The full EnemySideCovered is not used: its creep clause would drop almost every Roshan-pit ward.
-- Pure rules first, then the engine side (ward.lua wraps its spot lists with X.Drop and its objective spot with X.Keep).
-- Tests: tests/test_ward_cover_rules.lua.
local X = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")

-- An ally hero this close to the spot covers it (EnemySideCovered's ally radius).
X.ALLY_RADIUS = 1800
-- An enemy hero unseen this long counts as missing (EnemySideCovered's 5 s), and this many missing skip the spot.
X.UNSEEN_SECS = 5
X.UNSEEN_MIN = 3
-- An enemy hero seen this close to Roshan's pit in use (strength_push.lua ROSH_PIT_RADIUS) this recently: Roshan is
-- contested.
X.ROSH_RADIUS = 1600
X.ROSH_SECS = 10
-- The verdict per spot is kept this long per bot (ward mode asks for its spot lists every think).
X.CACHE_SECS = 1.0
-- One skip line per spot per bot this often.
X.LOG_GAP = 10

local function Dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Pure. spot: a ward spot table; ourSide: "radiant" | "dire". True for a contest spot on the enemy side.
function X.Applies(spot, ourSide)
	return spot ~= nil and spot.role == "contest" and spot.side ~= nil and spot.side ~= ourSide
end

-- Pure. sightings: one entry per living enemy hero, { ago = seconds since seen (nil: never seen), x, y }. The heroes
-- missing for more than UNSEEN_SECS.
function X.Unseen(sightings)
	local count = 0
	for _, seen in ipairs(sightings or {}) do
		if seen.ago == nil or seen.ago > X.UNSEEN_SECS then
			count = count + 1
		end
	end
	return count
end

-- Pure. The sighting nearest Roshan's pit (rosh: { x, y }) within ROSH_RADIUS in the last ROSH_SECS, and its distance;
-- nil when none.
function X.RoshanSighting(rosh, sightings)
	if rosh == nil then
		return nil
	end
	local best, bestDist = nil, math.huge
	for _, seen in ipairs(sightings or {}) do
		if seen.ago ~= nil and seen.ago <= X.ROSH_SECS and seen.x ~= nil and seen.y ~= nil then
			local dist = Dist(seen, rosh)
			if dist <= X.ROSH_RADIUS and dist < bestDist then
				best, bestDist = seen, dist
			end
		end
	end
	return best, best ~= nil and bestDist or nil
end

-- Pure. allies: allied heroes within ALLY_RADIUS of the spot (the warding bot not counted); unseen: X.Unseen;
-- roshSeen: an X.RoshanSighting. Returns true and why ("unseen" | "roshan") when the spot is skipped.
function X.Skip(allies, unseen, roshSeen)
	if (allies or 0) > 0 then
		return false, nil
	end
	if (unseen or 0) >= X.UNSEEN_MIN then
		return true, "unseen"
	end
	if roshSeen ~= nil then
		return true, "roshan"
	end
	return false, nil
end

-- Engine side.

local function OurSide()
	return GetTeam() == TEAM_RADIANT and "radiant" or "dire"
end

local function Sightings()
	local list = {}
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			local entry = { name = GetSelectedHeroName(pid) }
			if seen ~= nil and seen.time_since_seen ~= nil then
				entry.ago = seen.time_since_seen
				if seen.location ~= nil then
					entry.x, entry.y = seen.location.x, seen.location.y
				end
			end
			list[#list + 1] = entry
		end
	end
	return list
end

local function AlliesNear(bot, loc)
	local count = 0
	for i = 1, 5 do
		local ally = GetTeamMember(i)
		if
			ally ~= nil
			and ally ~= bot
			and not ally:IsNull()
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToLocationDistance(ally, loc) <= X.ALLY_RADIUS
		then
			count = count + 1
		end
	end
	return count
end

local function HeroName(unit)
	return (string.gsub(tostring(unit:GetUnitName()), "npc_dota_hero_", ""))
end

-- The verdict for one spot: skip, why. Team facts are read once per CACHE_SECS per bot, a spot's allies once per
-- CACHE_SECS per spot, and only for enemy-side contest spots.
local function Verdict(bot, spot, kind, now)
	local cache = bot._contestCover
	if cache == nil or now - cache.at >= X.CACHE_SECS or now < cache.at then
		local sightings = Sightings()
		local rosh = nil
		local roshLoc = Fu.GetCurrentRoshanLocation and Fu.GetCurrentRoshanLocation() or nil
		if roshLoc ~= nil then
			rosh = { x = roshLoc.x, y = roshLoc.y }
		end
		local roshSeen, roshDist = X.RoshanSighting(rosh, sightings)
		cache = { at = now, unseen = X.Unseen(sightings), roshSeen = roshSeen, roshDist = roshDist, spots = {} }
		bot._contestCover = cache
	end
	local key = string.format("%d,%d", math.floor(spot.location.x), math.floor(spot.location.y))
	local entry = cache.spots[key]
	if entry == nil then
		local allies = AlliesNear(bot, spot.location)
		local skip, why = X.Skip(allies, cache.unseen, cache.roshSeen)
		entry = { skip = skip, why = why }
		cache.spots[key] = entry
	end
	if entry.skip then
		bot._contestCoverLog = bot._contestCoverLog or {}
		if now - (bot._contestCoverLog[key] or -999) >= X.LOG_GAP then
			bot._contestCoverLog[key] = now
			local seen = cache.roshSeen
			pcall(
				print,
				string.format(
					"[SHy-WARD] t=%.0f %s contest-skip why=%s kind=%s at=%.0f,%.0f allies=0 unseen=%d rosh=%s roshDist=%d roshAgo=%.1f me=%d",
					now,
					HeroName(bot),
					tostring(entry.why),
					kind,
					spot.location.x,
					spot.location.y,
					cache.unseen,
					seen ~= nil and (string.gsub(tostring(seen.name), "npc_dota_hero_", "")) or "-",
					cache.roshDist ~= nil and math.floor(cache.roshDist) or -1,
					seen ~= nil and seen.ago or -1,
					math.floor(GetUnitToLocationDistance(bot, spot.location))
				)
			)
		end
	end
	return entry.skip, entry.why
end

-- Drops the enemy-side contest spots with no cover from a spot list (kind: "observer" | "sentry", for the log).
-- [SHy-WARD] t= <hero> contest-skip why=unseen|roshan kind= at=x,y allies=0 unseen= rosh=<hero|-> roshDist= roshAgo=
--   me= (once per spot per LOG_GAP per bot)
function X.Drop(bot, spots, kind)
	if bot == nil or type(spots) ~= "table" then
		return spots
	end
	local ourSide = OurSide()
	local any = false
	for _, spot in ipairs(spots) do
		if X.Applies(spot, ourSide) and spot.location ~= nil then
			any = true
			break
		end
	end
	if not any then
		return spots
	end
	local now = DotaTime()
	local out = {}
	for _, spot in ipairs(spots) do
		local skip = X.Applies(spot, ourSide) and spot.location ~= nil and Verdict(bot, spot, kind, now)
		if not skip then
			out[#out + 1] = spot
		end
	end
	return out
end

-- The objective ward spot (ward.lua GetObjectiveWardSpot: a Roshan or enemy-outpost spot) under the same rule: nil when
-- it is an enemy-side contest spot with no cover.
function X.Keep(bot, spot, kind)
	if bot == nil or spot == nil or spot.location == nil or not X.Applies(spot, OurSide()) then
		return spot, kind
	end
	if Verdict(bot, spot, "objective", DotaTime()) then
		return nil
	end
	return spot, kind
end

return X
