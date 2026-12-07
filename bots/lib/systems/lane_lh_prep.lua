-- Laning: step up to a dying creep (#386 item 2, maintainer live game 122). A laner waiting at the stand-off spot walked
-- in for its last hits and denies too late (game 122: 178 of 216 [SHy-LH] missed lines had walk=1). Now, with no last
-- hit or deny to take this think, the bot stands at the attack-range edge of the nearest lane creep under 50% HP (an
-- enemy one for the last hit, one of ours for the deny), on its own side, as long as every visible enemy hero stays
-- farther from that spot than his attack range + 150 (a melee hero counts as range 350). When the spot is not safe it
-- takes the safe point on the line toward it, else it keeps the stand-off spot. Not by an enemy tower (750), into the
-- tower-exit zone or a deep tower's reach, under 45% HP (LaneTowerRules.STANDOFF_HP) or with 2+ creeps hitting it.
-- The API side only; the rules are in lane_lh_prep_rules.lua (tests/test_lane_lh_prep_rules.lua).
-- [SHy-LANE] t= <hero> lh-prep creep= kind=lh|deny hp= dist= safe=yes|part nearest=
--   on a change of creep (or safe=), at most every 3 s per bot; hp: the creep's HP share, dist: bot to creep,
--   nearest: the nearest visible enemy hero's distance to the spot (-1: none)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_lh_prep_rules")
local WaitStill = require(GetScriptDirectory() .. "/lib/systems/lane_wait_still")

local X = {}

local function shortName(name)
	name = string.gsub(name or "", "npc_dota_hero_", "")
	name = string.gsub(name, "npc_dota_", "")
	return name
end

local function addCreeps(list, units, bot, creeps, kind, attackRange, enemyTower, inExitZone)
	for _, creep in pairs(creeps or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local spot = Fu.GetXUnitsTowardsLocation2(
				creep:GetLocation(),
				bot:GetLocation(),
				attackRange + creep:GetBoundingRadius() + Rules.EDGE_PAD
			)
			units[#units + 1] = { creep = creep, spot = spot }
			list[#list + 1] = {
				kind = kind,
				hp = creep:GetHealth(),
				hpShare = Fu.GetHP(creep),
				dist = GetUnitToUnitDistance(bot, creep),
				nearTower = enemyTower ~= nil and GetUnitToUnitDistance(creep, enemyTower) < Rules.TOWER_DIST,
				-- The exit zone and deep towers are looked up only for a creep that could be picked (below).
				blocked = false,
				spotFn = function()
					return (inExitZone ~= nil and inExitZone(spot)) or DeepTower.InReach(spot) ~= nil
				end,
			}
		end
	end
end

-- From the laning Think, where the old short-range wait spot was (after the last hits, denies, harass and aggro pull,
-- before the wait spot). ctx: { attackRange, damage (the bot's attack damage), enemyCreeps, allyCreeps (lane creeps near
-- the bot), enemyTower (the nearest enemy tower within 1200, may be nil), enemies (enemy heroes near), inExitZone
-- (function), onBot (enemy lane creeps hitting the bot) }. Returns true when it handled the think (moving to the spot
-- or standing on it).
function X.Think(bot, ctx)
	local okGate = Rules.Gate(Fu.GetHP(bot), LaneTowerRules.STANDOFF_HP, ctx.onBot)
	if not okGate then
		bot._lhPrepCreep = nil
		return false
	end
	local enemyTower = ctx.enemyTower
	if enemyTower ~= nil and (not Fu.IsValidBuilding(enemyTower) or not enemyTower:IsAlive()) then
		enemyTower = nil
	end
	local list, units = {}, {}
	addCreeps(list, units, bot, ctx.enemyCreeps, "lh", ctx.attackRange, enemyTower, ctx.inExitZone)
	addCreeps(list, units, bot, ctx.allyCreeps, "deny", ctx.attackRange, enemyTower, ctx.inExitZone)
	local s = { shortRange = LaneTowerRules.IsShortRange(ctx.attackRange), damage = ctx.damage }
	local index = Rules.Pick(list, s)
	-- A pick whose spot is blocked is dropped and the next one tried (a few creeps at most).
	while index ~= nil and list[index].spotFn() do
		list[index].blocked = true
		index = Rules.Pick(list, s)
	end
	if index == nil then
		bot._lhPrepCreep = nil
		return false
	end
	local heroes = {}
	local nearest = nil
	local target = units[index]
	for _, enemyHero in pairs(ctx.enemies or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemyHero) then
			local loc = enemyHero:GetLocation()
			heroes[#heroes + 1] = { x = loc.x, y = loc.y, range = enemyHero:GetAttackRange() }
		end
	end
	local botLoc = bot:GetLocation()
	local place = Rules.SafeSpot({ x = botLoc.x, y = botLoc.y }, { x = target.spot.x, y = target.spot.y }, heroes)
	if place == nil then
		bot._lhPrepCreep = nil
		return false
	end
	local spot = Vector(place.x, place.y, botLoc.z)
	for _, hero in ipairs(heroes) do
		local d = math.sqrt((hero.x - place.x) ^ 2 + (hero.y - place.y) ^ 2)
		if nearest == nil or d < nearest then
			nearest = d
		end
	end
	local now = DotaTime()
	local changed = bot._lhPrepCreep ~= target.creep or bot._lhPrepSafe ~= place.safe
	bot._lhPrepCreep, bot._lhPrepSafe = target.creep, place.safe
	if Rules.ShouldLog(changed, now, bot._lhPrepLogAt) then
		bot._lhPrepLogAt = now + Rules.LOG_GAP
		local creep = list[index]
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s lh-prep creep=%s kind=%s hp=%.2f dist=%d safe=%s nearest=%d",
				now,
				shortName(bot:GetUnitName()),
				shortName(target.creep:GetUnitName()),
				creep.kind,
				creep.hpShare,
				math.floor(creep.dist),
				place.safe,
				nearest ~= nil and math.floor(nearest) or -1
			)
		)
	end
	-- Stand still once there, no move while melded (#386 item 3, lane_wait_still.lua).
	WaitStill.Wait(bot, spot, "prep", nil, true)
	return true
end

return X
