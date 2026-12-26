-- Shared bot system: the hero lists in place of GetUnitList(UNIT_LIST_ALL) where only heroes count (#486).
--
-- UNIT_LIST_ALL holds about 126 units (median of 17 games), some 6 of them heroes. Going through it in Lua to find the
-- heroes cost 67 to 80 microseconds a call, the two hero lists 0 to 2 (game 253). Fu.WeAreStronger and retreat's
-- RefreshNearby read the hero lists below; farm looks for Lone Druid only for his bear. With those and retreat's
-- once-per-name summon check together, the A/B harness measured 3% to 5% less script time per frame than its control
-- arm in three of four team-games and no change in the fourth (games 254 and 255, #486), and the hero lists held the same heroes as the full list in every check (0 missing,
-- 0 too many, about 370 checks per team and game).
-- The hero lists cover the whole map. GetNearbyHeroes does not fit: it ends at 1600, and defend asks WeAreStronger
-- about 2500.
--
-- "[SHy-UNITS] source retreat=heroes|all", once per team when all ten heroes are known: what RefreshNearby walks.
local UnitScan = {}

-- Their golem, Tombstone and Supernova count in RefreshNearby, and only the full list has them. A Rubick can steal
-- these only from one of the three, so the three alone decide.
local SUMMONERS = {
	npc_dota_hero_warlock = true,
	npc_dota_hero_undying = true,
	npc_dota_hero_phoenix = true,
}
local LOOK_EVERY = 2 -- seconds of game time between two looks at the picks while one is still unknown

-- Whether a summoner plays in this game; nil until all heroes are known.
local summonerInGame, lookAt = nil, nil
local heroes, heroesAt = nil, nil

local function ReadHeroes()
	local units = {}
	for _, listType in ipairs({ UNIT_LIST_ALLIED_HEROES, UNIT_LIST_ENEMY_HEROES }) do
		for _, unit in pairs(GetUnitList(listType) or {}) do
			units[#units + 1] = unit
		end
	end
	return units
end

-- Every hero the team sees, on the whole map, asked once per frame. Callers must not change the table.
function UnitScan.Heroes()
	local now = GameTime()
	if heroes == nil or heroesAt ~= now then
		heroes, heroesAt = ReadHeroes(), now
	end
	return heroes
end

local function FindSummoner()
	local found = false
	for _, team in ipairs({ TEAM_RADIANT, TEAM_DIRE }) do
		for _, playerId in pairs(GetTeamPlayers(team)) do
			local name = GetSelectedHeroName(playerId)
			if name == nil or name == "" then
				return nil
			end
			found = found or SUMMONERS[name] == true
		end
	end
	return found
end

-- The units retreat's RefreshNearby walks: the heroes, or every unit while a summoner plays or a pick is unknown.
function UnitScan.ForRetreat(bot)
	if summonerInGame == nil then
		local now = GameTime()
		if lookAt == nil or now >= lookAt then
			lookAt = now + LOOK_EVERY
			summonerInGame = FindSummoner()
			if summonerInGame ~= nil then
				print(
					string.format(
						"[SHy-UNITS] t=%.0f %s source retreat=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						summonerInGame and "all" or "heroes"
					)
				)
			end
		end
	end
	if summonerInGame == false then
		return UnitScan.Heroes()
	end
	return GetUnitList(UNIT_LIST_ALL)
end

return UnitScan
