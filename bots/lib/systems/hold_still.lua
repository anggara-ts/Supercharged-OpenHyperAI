-- Stand still under Bloodseeker's Rupture or inside an active Techies Minefield Sign area, when standing costs less
-- than moving (#510; maintainer, live game 1c4f294 at 42:00: "should have been standing still when possible like under
-- rupture, ofcourse unless when it is more dangerous when standing still like in a team fight or under tower attack").
-- Rules and game data: hold_still_rules.lua. Called once per think from ItemUsageThink (ability_item_usage_generic.lua).
--
-- While the bot stands, bot._holdStill.untilAt is in the future and:
-- * OhaCastGuard (global_overrides.lua) skips every Lua mode Think, so no mode orders a move;
-- * the retreat GetDesire (mode_retreat_generic.lua) returns 0, because Valve's own retreat Think (we have none) would
--   walk the bot home and cannot be held;
-- * this file stops the bot once (Action_ClearActions(true)), again only when it is seen moving, and attacks an enemy in
--   attack range (heroes first) on a target change. Spells and items run as usual (their own thinks); a cast or a
--   channel (a TP home) is never cut: nothing is ordered while the bot casts or channels.
-- Valve's evasive-maneuvers mode can still move the bot (no hold reaches it): the end line counts the re-stops.
--
-- Cost: without an enemy Bloodseeker / Rubick / Techies, a field read per think. With one, one HasModifier per debuff
-- per think; with an enemy Techies also a 1 s enemy-unit scan for the sign (the probe and the fallback check).
--
-- Logs (on change only):
-- [SHy-HOLDSTILL] t= <hero> why=rupture|minefield act=stand|move
--   reason=cheaper|no-escape|tower|zone|danger|fight|ending|cap left= enemies= hp= cost= threat= mode=
-- [SHy-HOLDSTILL] t= <hero> why= end stood= moved= hpLost= walkCost= restops=
--   stood: seconds stood; moved: distance moved while standing; hpLost: HP lost while standing; walkCost: what walking
--   at the bot's speed for the stood seconds would have cost (Rules.MoveCost)
-- [SHy-HOLDSTILL] t= <hero> probe sign=<dist> heroMods=<names> signMods=<names> (an enemy Minefield Sign within 1100,
--   or sign=-1 signMods=unseen: a "minefield" modifier on the hero and no sign found; at most PROBE_MAX lines per bot
--   per game, when the names change)
-- [SHy-HOLDSTILL] t= <hero> error=<message> (the first 3 tick errors)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/hold_still_rules")

local X = {}

local FACTS_GAP = 0.2 -- seconds between fact refreshes while a debuff is on
local SIGN_SCAN_GAP = 1.0 -- seconds between enemy Minefield Sign scans (enemy Techies only)
local PROBE_MAX = 3
local MOVING_SPEED = 40 -- velocity above this while standing: something moved the bot, stop it again
local RESTOP_GAP = 0.1
local ATTACK_RETRY = 1.0 -- seconds before an attack on the same target is ordered again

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

-- The enemy lineup's debuff sources, once per bot (heroes are fixed after the draft).
local function sources(bot)
	local cached = bot._holdStillFoes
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
	local rupture, minefield = Rules.Sources(names)
	cached = { rupture = rupture, minefield = minefield }
	bot._holdStillFoes = cached
	return cached
end

local function modifierNames(unit, filter)
	local names = {}
	local okC, count = pcall(unit.NumModifiers, unit)
	if not okC or type(count) ~= "number" then
		return "?"
	end
	for i = 0, count - 1 do
		local okM, name = pcall(unit.GetModifierName, unit, i)
		if okM and type(name) == "string" and (filter == nil or string.find(name, filter, 1, true)) then
			names[#names + 1] = name
		end
	end
	return #names > 0 and table.concat(names, ",") or "none"
end

-- The probe line, at most PROBE_MAX per bot per game, when the names change. sign: the sign's distance (-1: the hero
-- has a minefield modifier but no enemy sign is in the list).
function X.Probe(bot, now, state, sign, heroMods, signMods)
	if state.probes >= PROBE_MAX then
		return
	end
	local key = heroMods .. "|" .. signMods
	if key == state.lastProbe then
		return
	end
	state.lastProbe = key
	state.probes = state.probes + 1
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s probe sign=%d heroMods=%s signMods=%s",
			now,
			heroName(bot),
			sign,
			heroMods,
			signMods
		)
	)
end

-- Enemy Minefield Sign within reach: the probe (which modifiers do the hero and the sign show?) and the fallback
-- check (the sign shows its active-minefield modifier and the bot stands in its aura). Returns true when the fallback
-- says the bot is in an active minefield.
local function scanSign(bot, now)
	local state = bot._holdStillSign
	if state == nil then
		state = { at = -999, probes = 0, active = false }
		bot._holdStillSign = state
	end
	if now - state.at < SIGN_SCAN_GAP then
		return state.active
	end
	state.at = now
	state.active = false
	-- The hero's own modifiers with "minefield" in the name: logged even when the sign unit is never found.
	local heroMinefieldMods = modifierNames(bot, "minefield")
	local signFound = false
	local okU, units = pcall(GetUnitList, UNIT_LIST_ENEMIES)
	for _, unit in pairs(okU and type(units) == "table" and units or {}) do
		if unit ~= nil and not unit:IsNull() and unit:IsAlive() and unit:GetUnitName() == Rules.MINEFIELD_SIGN_UNIT then
			local dist = GetUnitToUnitDistance(bot, unit)
			if dist <= Rules.MINEFIELD_AURA_RADIUS + 100 then
				signFound = true
				if dist <= Rules.MINEFIELD_AURA_RADIUS and unit:HasModifier(Rules.MINEFIELD_SIGN_MODIFIER) then
					state.active = true
				end
				X.Probe(bot, now, state, math.floor(dist), modifierNames(bot, nil), modifierNames(unit, nil))
			end
		end
	end
	if not signFound and heroMinefieldMods ~= "none" then
		X.Probe(bot, now, state, -1, modifierNames(bot, nil), "unseen")
	end
	return state.active
end

local function inTowerReach(bot)
	for _, tower in pairs(bot:GetNearbyTowers(1000, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local reach = (tower:GetAttackRange() or 700) + tower:GetBoundingRadius() + bot:GetBoundingRadius() + 50
			if GetUnitToUnitDistance(bot, tower) <= reach then
				return true
			end
		end
	end
	return false
end

-- An enemy ground effect on the bot (the minefield itself is not one: it is the reason to stand).
local function inEnemyZone(bot)
	local okZ, zones = pcall(GetAvoidanceZones)
	if not okZ or type(zones) ~= "table" then
		return false
	end
	local team = bot:GetTeam()
	for _, zone in pairs(zones) do
		if
			zone ~= nil
			and zone.location ~= nil
			and GetUnitToLocationDistance(bot, zone.location) <= (zone.radius or 0) + bot:GetBoundingRadius()
		then
			local abilityName = ""
			if zone.ability ~= nil then
				local okN, name = pcall(zone.ability.GetName, zone.ability)
				abilityName = okN and tostring(name) or ""
			end
			-- Whose zone: the caster's team, else the player id, else (as the retreat's evasive log does, the API's
			-- fields are not verified) the ability name against our heroes' names; unknown counts as an enemy's.
			local enemy = nil
			local caster = zone.caster
			if caster ~= nil and caster.GetTeam ~= nil then
				local okT, casterTeam = pcall(caster.GetTeam, caster)
				if okT and casterTeam ~= nil then
					enemy = casterTeam ~= team
				end
			end
			local playerId = zone.playerid or zone.player
			if enemy == nil and type(playerId) == "number" and playerId >= 0 then
				enemy = GetTeamForPlayer(playerId) ~= team
			end
			if enemy == nil then
				enemy = true
				for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
					if Fu.IsValid(ally) then
						local short = string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")
						if string.sub(abilityName, 1, #short + 1) == short .. "_" then
							enemy = false
							break
						end
					end
				end
			end
			if enemy and not string.find(abilityName, "minefield", 1, true) then
				return true
			end
		end
	end
	return false
end

local function facts(bot, why, left)
	local enemies = {}
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, Rules.THREAT_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemies[#enemies + 1] = enemy
		end
	end
	local allies = 0
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, Rules.THREAT_RADIUS, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and not Fu.IsSuspiciousIllusion(ally) then
			allies = allies + 1
		end
	end
	local speed = bot:GetCurrentMovementSpeed()
	return {
		why = why,
		left = left,
		health = bot:GetHealth(),
		threat = Rules.Threat(Fu.GetTotalEstimatedDamageToTarget(enemies, bot), left),
		enemies = #enemies,
		allies = math.max(1, allies),
		recentlyHit = bot:WasRecentlyDamagedByAnyHero(1.5),
		inTowerReach = inTowerReach(bot),
		inZone = inEnemyZone(bot),
		cost = Rules.MoveCost(why, speed, left, bot:GetMagicResist()),
		speed = speed,
	}
end

local function logDecision(bot, now, hold, s)
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s why=%s act=%s reason=%s left=%.1f enemies=%d hp=%.2f cost=%d threat=%d mode=%s",
			now,
			heroName(bot),
			hold.why,
			hold.act,
			hold.reason,
			s.left or 0,
			s.enemies or 0,
			Fu.GetHP(bot),
			math.floor(s.cost or 0),
			math.floor(s.threat or 0),
			modeName(bot:GetActiveMode())
		)
	)
end

-- Ends the stand (debuff gone, death, or a move decision): the end line, once per stand.
local function endStand(bot, now, hold)
	if hold.standAt == nil then
		return
	end
	local stood = now - hold.standAt
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s why=%s end stood=%.1f moved=%d hpLost=%d walkCost=%d restops=%d",
			now,
			heroName(bot),
			hold.why,
			stood,
			math.floor(hold.moved or 0),
			math.floor(math.max(0, (hold.standHealth or 0) - (bot:IsAlive() and bot:GetHealth() or 0))),
			math.floor(Rules.MoveCost(hold.why, hold.speed or 0, stood, hold.magicResist or 0)),
			hold.restops or 0
		)
	)
	hold.standAt = nil
	hold.untilAt = nil
end

-- An enemy in attack range (heroes first), or nil. Strict range: an attack on a target at the edge would chase.
local function attackTarget(bot)
	local range = bot:GetAttackRange()
	local best = nil
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, range, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and Fu.CanBeAttacked(enemy) and GetUnitToUnitDistance(bot, enemy) <= range then
			if best == nil or enemy:GetHealth() < best:GetHealth() then
				best = enemy
			end
		end
	end
	if best ~= nil then
		return best
	end
	for _, creep in pairs(bot:GetNearbyCreeps(range, true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and GetUnitToUnitDistance(bot, creep) <= range then
			if best == nil or creep:GetHealth() < best:GetHealth() then
				best = creep
			end
		end
	end
	return best
end

-- The stand's orders for this think: stop once, stop again only when moving, attack in place on a target change.
local function standOrders(bot, now, hold)
	local location = bot:GetLocation()
	if hold.lastLoc ~= nil then
		local dx, dy = location.x - hold.lastLoc.x, location.y - hold.lastLoc.y
		hold.moved = (hold.moved or 0) + math.sqrt(dx * dx + dy * dy)
	end
	hold.lastLoc = location
	if bot:IsCastingAbility() or bot:IsChanneling() then
		return
	end
	if not hold.stopped then
		hold.stopped = true
		hold.stopAt = now
		bot:Action_ClearActions(true)
	else
		local velocity = bot:GetVelocity()
		local speed = velocity ~= nil and math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y) or 0
		if speed > MOVING_SPEED and now - (hold.stopAt or -999) >= RESTOP_GAP then
			hold.stopAt = now
			hold.restops = (hold.restops or 0) + 1
			hold.attackTarget = nil
			bot:Action_ClearActions(true)
			return
		end
	end
	local target = attackTarget(bot)
	if target == nil then
		return
	end
	if target ~= hold.attackTarget or now - (hold.attackAt or -999) >= ATTACK_RETRY then
		if bot:GetAttackTarget() ~= target then
			hold.attackTarget = target
			hold.attackAt = now
			bot:Action_AttackUnit(target, true)
		end
	end
end

local function tick(bot)
	if bot == nil then
		return
	end
	local hold = bot._holdStill
	if not bot:IsAlive() then
		if hold ~= nil then
			endStand(bot, DotaTime(), hold)
			bot._holdStill = nil
		end
		return
	end
	local foes = bot._holdStillFoes or sources(bot)
	if foes == nil or not (foes.rupture or foes.minefield) then
		return
	end
	local now = DotaTime()
	local why = nil
	if foes.rupture and bot:HasModifier(Rules.RUPTURE_MODIFIER) then
		why = "rupture"
	elseif foes.minefield then
		local signActive = scanSign(bot, now)
		if bot:HasModifier(Rules.MINEFIELD_HERO_MODIFIER) or signActive then
			why = "minefield"
		end
	end
	if why == nil then
		if hold ~= nil then
			endStand(bot, now, hold)
			bot._holdStill = nil
		end
		return
	end
	if hold == nil or hold.why ~= why then
		if hold ~= nil then
			endStand(bot, now, hold)
		end
		hold = { why = why, startAt = now }
		bot._holdStill = hold
	end
	if now - (hold.factsAt or -999) >= FACTS_GAP then
		hold.factsAt = now
		local left
		if why == "rupture" then
			left = Fu.GetModifierTime(bot, Rules.RUPTURE_MODIFIER)
			if Rules.Refreshed(hold.lastLeft, left) then
				hold.startAt = now
			end
		else
			left = Rules.MinefieldLeft(Fu.GetModifierTime(bot, Rules.MINEFIELD_HERO_MODIFIER), hold.startAt, now)
		end
		hold.lastLeft = left
		local s = facts(bot, why, left)
		s.channelling = bot:IsCastingAbility() or bot:IsChanneling()
		local act, reason = Rules.Decide(s)
		if act ~= nil and now - hold.startAt > Rules.MaxStand(why) then
			act, reason = "move", "cap"
		end
		if act ~= nil then
			local settled = Rules.Settle(hold.act, hold.actAt, act, now)
			if settled ~= act then
				act, reason = settled, hold.reason
			end
			if act ~= hold.act or reason ~= hold.reason then
				if act ~= hold.act then
					hold.actAt = now
				end
				hold.act, hold.reason = act, reason
				logDecision(bot, now, hold, s)
			end
			if act == "stand" and hold.standAt == nil then
				hold.standAt, hold.standHealth = now, bot:GetHealth()
				hold.speed, hold.magicResist = s.speed, bot:GetMagicResist()
				hold.moved, hold.restops, hold.lastLoc, hold.stopped = 0, 0, nil, false
			elseif act == "move" then
				endStand(bot, now, hold)
			end
		end
	end
	if hold.act == "stand" and hold.standAt ~= nil then
		hold.untilAt = now + 0.5
		standOrders(bot, now, hold)
	else
		hold.untilAt = nil
	end
end

-- The tick runs under pcall in ItemUsageThink, which would hide an error: the first ERROR_MAX print here.
local ERROR_MAX = 3
local errors = 0
function X.Tick(bot)
	local ok, err = pcall(tick, bot)
	if not ok and errors < ERROR_MAX then
		errors = errors + 1
		local okName, name = pcall(heroName, bot)
		pcall(
			print,
			string.format(
				"[SHy-HOLDSTILL] t=%.0f %s error=%s",
				DotaTime(),
				okName and name or "?",
				(string.gsub(tostring(err), "\n", " | "))
			)
		)
	end
end

-- Is the bot standing still now (read by OhaCastGuard and the retreat GetDesire through bot._holdStill)?
function X.Holding(bot, now)
	local hold = bot ~= nil and bot._holdStill or nil
	return hold ~= nil and hold.untilAt ~= nil and (now or DotaTime()) < hold.untilAt
end

return X
