-- Step out of a lingering enemy ground area (Shrapnel, Freezing Field, Static Storm), for every bot in every mode
-- (PR #327; maintainer, live game 5037a70 63:19: "step out of sharpnel should be generic, not only this case": Primal
-- Beast and Bloodseeker stood in Sniper's Shrapnel through a push hold). Rules and game data: ground_aoe_rules.lua.
--
-- Where: called once per think from ItemUsageThink (ability_item_usage_generic.lua), next to hold_still's tick,
-- because that think runs for every bot whatever its mode, and the stand-still of #511 that it must give way to is
-- decided there too. While a step runs, bot._aoeStep.untilAt is in the future and OhaCastGuard (global_overrides.lua)
-- skips every Lua mode Think, as for #511's stand, so no mode walks the bot back in before it is out; then the mode
-- goes on. Valve's own modes (evasive maneuvers, item, watcher) are not held.
--
-- Not while the bot casts, channels, attacks an enemy hero, stands under #511's hold (Rupture / Minefield), is
-- Ruptured (walking costs Rupture damage: hold_still's rule decides, this one never moves a Ruptured bot), retreats
-- (the retreat already walks it away), is debuff immune, or hits an enemy building in range (Rules.MayStep); the
-- same gate ends a running step.
--
-- Cost: the enemy lineup is read once per bot; with no enemy (or Rubick) that casts one of the areas, nothing per
-- think. With one, one HasModifier per such area per think; the rest (caster, zones, towers) only when the bot has the
-- modifier.
--
-- Log (once per step, so once per area): [SHy-AOE] t= <hero> step-out why=<modifier> mode= from=x,y to=x,y
--   src=zone|caster-centre|caster|back radius= dist= (src=zone: GetAvoidanceZones listed the area); and [SHy-AOE] t= <hero> skip why=<modifier> reason= mode= (once per 5s per bot).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/ground_aoe_rules")

local X = {}

local ARRIVED = 60 -- the step is done this close to its point
local SKIP_LOG_GAP = 5
local CASTER_RADIUS = 2500 -- a caster further than this is not the area's (Shrapnel's cast range is 1800)

local modeNames = nil
local function modeName(mode)
	if modeNames == nil then
		modeNames = {}
		for name, id in pairs(_G) do
			if
				type(name) == "string"
				and type(id) == "number"
				and string.sub(name, 1, 9) == "BOT_MODE_"
				and string.sub(name, 1, 16) ~= "BOT_MODE_DESIRE_"
			then
				modeNames[id] = string.lower(string.sub(name, 10))
			end
		end
	end
	return modeNames[mode] or tostring(mode)
end

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- The area modifiers this bot looks for (Rules.Sources on the enemy lineup), once per bot.
local function sources(bot)
	local cached = bot._aoeSources
	if cached ~= nil then
		return cached
	end
	local names = {}
	local okT, players = pcall(GetTeamPlayers, GetOpposingTeam())
	if okT and type(players) == "table" then
		for _, pid in ipairs(players) do
			local okN, name = pcall(GetSelectedHeroName, pid)
			if okN and type(name) == "string" and name ~= "" then
				names[#names + 1] = name
			end
		end
	end
	if #names == 0 then
		return nil
	end
	cached = Rules.Sources(names)
	bot._aoeSources = cached
	return cached
end

-- The seen enemy hero who casts this area (by name; a Rubick when the caster's own hero is not seen), or nil.
local function findCaster(bot, area)
	local rubick = nil
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() and GetUnitToUnitDistance(bot, enemy) <= CASTER_RADIUS then
			local name = enemy:GetUnitName()
			if name == area.hero then
				return enemy
			elseif name == "npc_dota_hero_rubick" then
				rubick = enemy
			end
		end
	end
	return rubick
end

-- The area's radius: the caster's ability special when it is seen and has the ability, else the table's.
local function areaRadius(caster, area)
	if caster == nil then
		return area.radius
	end
	local ok, radius = pcall(function()
		local ability = caster:GetAbilityByName(area.ability)
		if ability == nil or ability:GetLevel() <= 0 then
			return nil
		end
		return ability:GetSpecialValueInt(area.special)
	end)
	if ok and type(radius) == "number" and radius > 0 then
		return radius
	end
	return area.radius
end

-- An avoidance zone of this ability that holds the bot (GetAvoidanceZones; whether the engine lists these areas is
-- unverified, so this is a bonus: the src= field of the log shows when it does). Returns { x, y }, radius or nil.
local function findZone(bot, area)
	local okZ, zones = pcall(GetAvoidanceZones)
	if not okZ or type(zones) ~= "table" then
		return nil
	end
	for _, zone in pairs(zones) do
		if zone ~= nil and zone.location ~= nil and zone.ability ~= nil then
			local okN, name = pcall(zone.ability.GetName, zone.ability)
			local radius = zone.radius or area.radius
			if
				okN
				and name == area.ability
				and GetUnitToLocationDistance(bot, zone.location) <= radius + bot:GetBoundingRadius()
			then
				return { x = zone.location.x, y = zone.location.y }, radius
			end
		end
	end
	return nil
end

local function enemyTowers(bot)
	local towers = {}
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local okR, range = pcall(tower.GetAttackRange, tower)
			local reach = ((okR and type(range) == "number" and range > 0) and range or 700)
				+ tower:GetBoundingRadius()
				+ bot:GetBoundingRadius()
			local location = tower:GetLocation()
			towers[#towers + 1] = { x = location.x, y = location.y, reach = reach }
		end
	end
	return towers
end

local function attackingHero(bot)
	local target = bot:GetAttackTarget()
	return target ~= nil and Fu.IsValidHero(target) and target:GetTeam() ~= bot:GetTeam()
end

local function holdStillOn(bot, now)
	local hold = bot._holdStill
	return hold ~= nil and hold.untilAt ~= nil and now < hold.untilAt
end

local function logSkip(bot, now, modifier, reason)
	if now < (bot._aoeSkipLogAt or -999) then
		return
	end
	bot._aoeSkipLogAt = now + SKIP_LOG_GAP
	pcall(
		print,
		string.format(
			"[SHy-AOE] t=%.0f %s skip why=%s reason=%s mode=%s",
			now,
			heroName(bot),
			modifier,
			reason,
			modeName(bot:GetActiveMode())
		)
	)
end

-- Rules.MayStep's facts. sieging: the attack target is an enemy building within attack range + 200.
local function mayStep(bot, now, mode)
	local target = bot:GetAttackTarget()
	local sieging = false
	if target ~= nil and not target:IsNull() and target:IsBuilding() and target:GetTeam() ~= bot:GetTeam() then
		sieging = GetUnitToUnitDistance(bot, target) <= bot:GetAttackRange() + 200
	end
	return Rules.MayStep({
		casting = bot:IsCastingAbility() or bot:IsUsingAbility(),
		channelling = bot:IsChanneling(),
		holdStill = holdStillOn(bot, now),
		ruptured = bot:HasModifier("modifier_bloodseeker_rupture"),
		attackingHero = attackingHero(bot),
		retreating = mode == BOT_MODE_RETREAT or mode == BOT_MODE_EVASIVE_MANEUVERS,
		magicImmune = bot:IsMagicImmune(),
		sieging = sieging,
	})
end

local function startStep(bot, now, modifier, area)
	local mode = bot:GetActiveMode()
	local ok, why = mayStep(bot, now, mode)
	if not ok then
		logSkip(bot, now, modifier, why)
		return
	end
	local botLoc = bot:GetLocation()
	local caster = findCaster(bot, area)
	local radius = areaRadius(caster, area)
	local centre, zoneRadius = findZone(bot, area)
	local centreFrom = nil
	if centre ~= nil then
		radius = zoneRadius or radius
	elseif area.centred and caster ~= nil then
		local casterLoc = caster:GetLocation()
		centre, centreFrom = { x = casterLoc.x, y = casterLoc.y }, "caster-centre"
	end
	local casterPoint = nil
	if centre == nil and caster ~= nil then
		local casterLoc = caster:GetLocation()
		casterPoint = { x = casterLoc.x, y = casterLoc.y }
	end
	local fountain = Fu.GetTeamFountain()
	local x, y, src = Rules.StepOutPoint({
		bot = { x = botLoc.x, y = botLoc.y },
		radius = radius,
		centre = centre,
		centreFrom = centreFrom,
		caster = casterPoint,
		back = fountain ~= nil and { x = fountain.x, y = fountain.y } or nil,
		towers = enemyTowers(bot),
		passable = function(px, py)
			return IsLocationPassable(Vector(px, py, botLoc.z))
		end,
	})
	if x == nil then
		logSkip(bot, now, modifier, "no-point")
		return
	end
	local dx, dy = x - botLoc.x, y - botLoc.y
	local distance = math.sqrt(dx * dx + dy * dy)
	bot._aoeStep = {
		modifier = modifier,
		x = x,
		y = y,
		z = botLoc.z,
		untilAt = now + Rules.StepSeconds(distance, bot:GetCurrentMovementSpeed()),
		linger = area.linger or 0,
	}
	bot:Action_MoveToLocation(Vector(x, y, botLoc.z))
	pcall(
		print,
		string.format(
			"[SHy-AOE] t=%.0f %s step-out why=%s mode=%s from=%d,%d to=%d,%d src=%s radius=%d dist=%d",
			now,
			heroName(bot),
			modifier,
			modeName(mode),
			math.floor(botLoc.x),
			math.floor(botLoc.y),
			math.floor(x),
			math.floor(y),
			src,
			math.floor(radius),
			math.floor(distance)
		)
	)
end

-- Ends a running step. done: it ran its course (arrived or timed out): the area's modifier is not read again for its
-- linger + 0.5s (the slow stays on a bot that already left the area).
local function endStep(bot, now, step, done)
	bot._aoeStep = nil
	if done then
		bot._aoeAfter = bot._aoeAfter or {}
		bot._aoeAfter[step.modifier] = now + step.linger + 0.5
	end
end

function X.Tick(bot)
	if bot == nil or not bot:IsAlive() then
		if bot ~= nil then
			bot._aoeStep = nil
		end
		return
	end
	local now = DotaTime()
	local step = bot._aoeStep
	if step ~= nil then
		-- The step's gate on every think (a cast, a fight, a retreat or #511's stand that starts mid-step ends it).
		if not mayStep(bot, now, bot:GetActiveMode()) then
			endStep(bot, now, step, false)
			return
		end
		if now >= step.untilAt or GetUnitToLocationDistance(bot, Vector(step.x, step.y, step.z)) <= ARRIVED then
			endStep(bot, now, step, true)
			return
		end
		bot:Action_MoveToLocation(Vector(step.x, step.y, step.z))
		return
	end
	local list = sources(bot)
	if list == nil or #list == 0 then
		return
	end
	local after = bot._aoeAfter
	for _, modifier in ipairs(list) do
		if (after == nil or now >= (after[modifier] or -999)) and bot:HasModifier(modifier) then
			startStep(bot, now, modifier, Rules.AREAS[modifier])
			return
		end
	end
end

return X
