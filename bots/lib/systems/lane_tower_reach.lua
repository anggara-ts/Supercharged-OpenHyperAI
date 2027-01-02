-- Laning next to an enemy tower, the API side (live game 187, maintainer: "attacking hero would aggro tower to him. it's
-- better to attack the tower, or walk back outside tower range for safety, not standing still inside"). An attack on an
-- enemy hero inside an enemy tower's range draws the tower's aggro. One margin for "inside the tower's reach" everywhere
-- here: LaneTowerRules.Reach (attack range + both bounding radii, centre to centre) + EXIT_MARGIN (LaneTowerRules.InZone),
-- the same zone TowerExit steps out of. The pure rules are in lane_tower_rules.lua (TowerKillOk, IdleAct).
--   bot._inEnemyTowerReachAt   DotaTime() of the last look that found the bot inside a zone (nil: never). A reader treats
--                              nil, or a value older than a second, as "not inside".
--   [SHy-LANE] t= <hero> tower-idle act=kill target= targetHp= hits= hp= towerHit= tower=
--                              the kill exception let a hero attack go out by an enemy tower; every 3 s at most per bot
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")

local X = {}

-- Read on first use (the tower id globals), as DeepTower's ids.
local T1_IDS = nil
local LOOK_RADIUS = 1600

local function reachOf(tower, unit)
	local okRange, range = pcall(function()
		return tower:GetAttackRange()
	end)
	return LaneTowerRules.Reach(okRange and range or nil, tower:GetBoundingRadius(), unit:GetBoundingRadius())
end

-- The enemy towers to check: the ones the bot sees within the API's 1600 radius, and the three enemy T1 handles
-- (GetTower; the laning harass read only its own lane's T1 handle, and at t=125 the engage started by the Dire mid T1).
local function towers(bot)
	local list = {}
	for _, tower in pairs(bot:GetNearbyTowers(LOOK_RADIUS, true) or {}) do
		if Fu.IsValidBuilding(tower) then
			list[#list + 1] = tower
		end
	end
	T1_IDS = T1_IDS or { TOWER_TOP_1, TOWER_MID_1, TOWER_BOT_1 }
	local enemyTeam = GetOpposingTeam()
	for _, id in ipairs(T1_IDS) do
		local tower = GetTower(enemyTeam, id)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			list[#list + 1] = tower
		end
	end
	return list
end

-- The enemy tower whose zone holds the bot, or nil. Sets bot._inEnemyTowerReachAt when one does.
function X.InReach(bot)
	for _, tower in ipairs(towers(bot)) do
		if LaneTowerRules.InZone(GetUnitToUnitDistance(bot, tower), reachOf(tower, bot)) then
			bot._inEnemyTowerReachAt = DotaTime()
			return tower
		end
	end
	return nil
end

-- The enemy tower whose zone holds the hero or the spot the bot would attack him from (its attack range from him, on its
-- side; the bot's own spot when he is in range already), or nil.
function X.NearAttack(bot, hero, attackRange)
	local botLoc, heroLoc = bot:GetLocation(), hero:GetLocation()
	local dist = GetUnitToUnitDistance(bot, hero)
	local spot = botLoc
	if dist > attackRange and dist > 0 then
		spot = heroLoc + (botLoc - heroLoc) * (attackRange / dist)
	end
	for _, tower in ipairs(towers(bot)) do
		if
			LaneTowerRules.InZone(GetUnitToUnitDistance(hero, tower), reachOf(tower, hero))
			or LaneTowerRules.InZone(GetUnitToLocationDistance(tower, spot), reachOf(tower, bot))
		then
			return tower
		end
	end
	return nil
end

-- The kill exception (LaneTowerRules.TowerKillOk): the hero dies to our next KILL_HITS hits and we survive the tower's
-- shots and his hits meanwhile. Damage after armor (GetActualIncomingDamage), the tower's damage from the game files.
function X.KillOk(bot, hero, tower)
	if not Fu.IsValidHero(hero) or tower == nil or tower:IsNull() then
		return false
	end
	local ourHit = hero:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
	-- The tower's damage from the game files (#348): an enemy tower in fog refuses GetAttackDamage.
	local towerHit = bot:GetActualIncomingDamage(Fu.TowerValues.Damage(tower) or 0, DAMAGE_TYPE_PHYSICAL)
	local heroHit = bot:GetActualIncomingDamage(hero:GetAttackDamage() or 0, DAMAGE_TYPE_PHYSICAL)
	local ok = LaneTowerRules.TowerKillOk(hero:GetHealth(), ourHit, bot:GetHealth(), towerHit, heroHit)
	if ok and DotaTime() >= (bot._towerKillLogAt or -999) then
		bot._towerKillLogAt = DotaTime() + 3
		print(
			string.format(
				"[SHy-LANE] t=%.0f %s tower-idle act=kill target=%s targetHp=%d hits=%.1f hp=%d towerHit=%d tower=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				(string.gsub(hero:GetUnitName(), "npc_dota_hero_", "")),
				hero:GetHealth(),
				ourHit > 0 and hero:GetHealth() / ourHit or -1,
				bot:GetHealth(),
				towerHit,
				(string.gsub(tower:GetUnitName(), "npc_dota_", ""))
			)
		)
	end
	return ok
end

-- An attack on this hero would draw an enemy tower: the hero or our attack spot is in a tower's zone, and the kill
-- exception does not hold. Returns blocked, tower.
function X.HeroAttackBlocked(bot, hero, attackRange)
	local tower = X.NearAttack(bot, hero, attackRange)
	if tower == nil then
		return false, nil
	end
	return not X.KillOk(bot, hero, tower), tower
end

return X
