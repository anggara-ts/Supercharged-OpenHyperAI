-- Laning: a free enemy wave (#71, live game on build 56070de, 0:38-2:00). Enemy lane creeps in front of the bot that
-- none of our lane creeps is fighting (our wave was pulled away by the enemy supports' creep-aggro pull, #356, or
-- died) used to stand there while the bot waited for last hits that never came: nothing else lowered their HP. With
-- no enemy hero set to punish, the bot now hits them, lowest HP first (a support next to its core leaves the kills),
-- and when they hit it from outside our tower's range it first walks to our tower so the tower takes them. It stops
-- once our wave is back with them, our tower shoots them (the last-hit timing then predicts the tower's shots) or they
-- are dead. A last-hit swing going out, or team roam's overlay owning a hit, still wins. The API side only; the
-- rules are in lane_free_wave_rules.lua (tests/test_lane_free_wave_rules.lua).
-- [SHy-LANE] t= <hero> free-wave act=hit|tower|stop why= creeps= ours= onBot= dist= hp= lh= target=
--   on a change of act (stop: the wave is no longer free, why= says how), at most every 5 s per bot. lh= the bot's
--   last hits, so the lines from start to stop show what the wave gave.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_free_wave_rules")

local X = {}

-- Our lane creeps are looked for this far from the bot: one within OURS_RADIUS of an enemy creep at the bot's attack
-- range + REACH_PAD can be about 1500 away.
local OURS_SCAN = 1600
-- Enemy heroes within this of the bot count for "outnumbered" (both sides).
local SIDE_RADIUS = 1200
-- Our tower counts when the spot by it is at most this far: farther, the walk under creep hits costs more than it saves.
local TOWER_WALK = 1600
-- The spot is this far from our tower toward our fountain; the bot is there within AT_TOWER of it.
local TOWER_BACK = 150
local AT_TOWER = 200
-- An enemy creep this close past an enemy tower's reach is not a target (the bot would stand in the tower's range).
local ENEMY_TOWER_PAD = 150
-- LastHitTiming phases in which a last-hit swing is going out (lane_aggro_step.lua's SWING_PHASES): not "hold", which
-- waits after a cancel for the hit to become sure, and with nothing else hitting a free creep it never does (the live
-- game: cancel why=survives again and again).
local SWING_PHASES = { windup = true, decided = true }
-- A free-wave think older than this many seconds starts over (log state, target).
local STALE_AFTER = 2

local function shortName(name)
	name = string.gsub(name or "", "npc_dota_hero_", "")
	name = string.gsub(name, "npc_dota_", "")
	return name
end

local function attackRangeOf(unit, default)
	local ok, range = pcall(function()
		return unit:GetAttackRange()
	end)
	if ok and type(range) == "number" and range > 0 then
		return range
	end
	return default
end

-- Our tower to walk the creeps under: the nearest of ours within 1600, else our lane T1. Returns tower, range, spot.
local function ourTower(bot, ourT1)
	local tower = nil
	for _, candidate in ipairs(bot:GetNearbyTowers(1600, false) or {}) do
		if Fu.IsValidBuilding(candidate) and candidate:IsAlive() then
			tower = candidate
			break
		end
	end
	if tower == nil and ourT1 ~= nil and Fu.IsValidBuilding(ourT1) and ourT1:IsAlive() then
		tower = ourT1
	end
	if tower == nil then
		return nil
	end
	local towerLoc = tower:GetLocation()
	local home = Fu.GetTeamFountain() - towerLoc
	local spot = towerLoc
	if home:Length2D() > 1 then
		spot = towerLoc + home:Normalized() * TOWER_BACK
	end
	-- Game data (scripts/npc/npc_units.txt, 7.42): every lane tower's AttackRange is 700; the default when unread.
	return tower, attackRangeOf(tower, 700), spot
end

local function enemyTowerReaches(bot)
	local list = {}
	for _, tower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			list[#list + 1] = {
				tower = tower,
				reach = LaneTowerRules.Reach(
					attackRangeOf(tower, nil),
					tower:GetBoundingRadius(),
					bot:GetBoundingRadius()
				) + ENEMY_TOWER_PAD,
			}
		end
	end
	return list
end

local function logState(bot, state, result, dist, target)
	local now = DotaTime()
	if not Rules.ShouldLog(state, bot._freeWaveLogged, now, bot._freeWaveLogAt) then
		return
	end
	bot._freeWaveLogged = state
	bot._freeWaveLogAt = now + Rules.LOG_GAP
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s free-wave act=%s why=%s creeps=%d ours=%d onBot=%d dist=%d hp=%.2f lh=%d target=%s",
			now,
			shortName(bot:GetUnitName()),
			state,
			result.why or "-",
			result.creeps or 0,
			result.ours or 0,
			result.onBot or 0,
			math.floor(dist or -1),
			Fu.GetHP(bot),
			bot:GetLastHits(),
			target ~= nil and shortName(target:GetUnitName()) or "-"
		)
	)
end

-- From the laning Think, after the creep-aggro step and before the deny / last hit. ctx: { ourT1 (our lane T1, may be
-- nil), enemies (enemy heroes near the bot), leaveKills (a support with a core next to it), inExitZone (function:
-- is this location back inside the enemy tower the bot just walked out of) }. Returns true when it gave the order.
function X.Think(bot, ctx)
	local now = DotaTime()
	-- A free-wave think more than STALE_AFTER s ago (the bot left laning or died meanwhile): its log state and target
	-- are dropped, so the next start prints again.
	if now - (bot._freeWaveSeenAt or -999) > STALE_AFTER then
		bot._freeWaveLogged = nil
		bot._freeWaveTarget = nil
	end
	bot._freeWaveSeenAt = now
	local range = bot:GetAttackRange()
	local reach = range + Rules.REACH_PAD
	-- First the creeps in reach and our creeps with them: in lane most thinks end here (our wave is with theirs),
	-- before the towers and heroes are looked up.
	local units, creeps, prev = {}, {}, nil
	local inReach, ours = 0, 0
	local allyCreeps = nil
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(1600, reach + 50), true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			if allyCreeps == nil then
				allyCreeps = {}
				for _, ally in ipairs(bot:GetNearbyLaneCreeps(OURS_SCAN, false) or {}) do
					if Fu.IsValid(ally) then
						allyCreeps[#allyCreeps + 1] = ally
					end
				end
			end
			local count = 0
			for _, ally in ipairs(allyCreeps) do
				if GetUnitToUnitDistance(ally, creep) <= Rules.OURS_RADIUS then
					count = count + 1
				end
			end
			local dist = GetUnitToUnitDistance(bot, creep)
			if dist <= reach then
				inReach = inReach + 1
				ours = ours + count
			end
			units[#units + 1] = creep
			creeps[#creeps + 1] = {
				hp = creep:GetHealth(),
				dist = dist,
				onBot = creep:GetAttackTarget() == bot,
				ours = count,
				inTower = false,
				blocked = false,
			}
			if creep == bot._freeWaveTarget then
				prev = #creeps
			end
		end
	end
	local s = {
		creeps = creeps,
		range = range,
		damage = bot:GetAttackDamage(),
		leaveKills = ctx.leaveKills == true,
		prev = prev,
	}
	local tower, spot = nil, nil
	if inReach > 0 and ours == 0 then
		local towerRange
		tower, towerRange, spot = ourTower(bot, ctx.ourT1)
		local towerTarget = tower ~= nil and tower:GetAttackTarget() or nil
		local enemyTowers = enemyTowerReaches(bot)
		for _, enemyTower in ipairs(enemyTowers) do
			if GetUnitToUnitDistance(enemyTower.tower, bot) <= enemyTower.reach then
				s.botBlocked = true
			end
		end
		for index, creep in ipairs(creeps) do
			local unit = units[index]
			local loc = unit:GetLocation()
			if tower ~= nil then
				creep.inTower = GetUnitToUnitDistance(tower, unit) <= towerRange
				-- Our tower shoots a creep of this wave (or this one): the last-hit timing predicts its shots.
				if
					creep.dist <= reach
					and Fu.IsValid(towerTarget)
					and towerTarget:IsCreep()
					and towerTarget:GetTeam() ~= bot:GetTeam()
					and GetUnitToUnitDistance(towerTarget, unit) <= Rules.OURS_RADIUS
				then
					s.towerFights = true
				end
			end
			for _, enemyTower in ipairs(enemyTowers) do
				if GetUnitToUnitDistance(enemyTower.tower, unit) <= enemyTower.reach then
					creep.blocked = true
					break
				end
			end
			if not creep.blocked and ctx.inExitZone ~= nil and ctx.inExitZone(loc) then
				creep.blocked = true
			end
			if not creep.blocked and creep.dist <= reach and DeepTower.InReach(loc) ~= nil then
				creep.blocked = true
			end
		end
		local threat, enemies = false, 0
		for _, enemyHero in ipairs(ctx.enemies or {}) do
			if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				local dist = GetUnitToUnitDistance(bot, enemyHero)
				if dist <= SIDE_RADIUS then
					enemies = enemies + 1
				end
				if dist <= attackRangeOf(enemyHero, 150) + Rules.HERO_PAD then
					threat = true
				end
			end
		end
		local allies = 1
		if threat then
			for _, ally in ipairs(Fu.GetNearbyHeroes(bot, SIDE_RADIUS, false, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
					allies = allies + 1
				end
			end
		end
		local timing = bot._lhTiming
		s.threat, s.allies, s.enemies = threat, allies, enemies
		s.busy = bot._harassReset ~= nil or (bot._aggroBackUntil ~= nil and now < bot._aggroBackUntil)
		-- A last-hit swing going out, or team roam's last-hit overlay owning a hit (bot._lhOwn, last_hit_overlay.lua):
		-- an order from here would replace that swing.
		s.swingOut = bot._lhOwn ~= nil
			or (timing ~= nil and SWING_PHASES[timing.phase] == true and Fu.IsValid(timing.creep))
		s.towerNear = spot ~= nil and GetUnitToLocationDistance(bot, spot) <= TOWER_WALK
		s.atTower = spot ~= nil and GetUnitToLocationDistance(bot, spot) <= AT_TOWER
	end
	local result = Rules.Decide(s)
	local onBot = 0
	for _, creep in ipairs(creeps) do
		if creep.onBot and creep.dist <= reach then
			onBot = onBot + 1
		end
	end
	result.onBot = onBot
	local state = Rules.LogState(result)
	if result.act == "tower" then
		bot._freeWaveTarget = nil
		logState(bot, state, result, GetUnitToLocationDistance(bot, spot), tower)
		LastHitTiming.Clear(bot)
		bot:Action_MoveToLocation(spot)
		return true
	end
	if result.act == "hit" then
		local target = units[result.target]
		bot._freeWaveTarget = target
		logState(bot, state, result, creeps[result.target].dist, target)
		LastHitTiming.Clear(bot)
		bot:SetTarget(target)
		if bot:GetAttackTarget() ~= target then
			bot:Action_AttackUnit(target, false)
		end
		return true
	end
	if state == "stop" then
		bot._freeWaveTarget = nil
		local nearest = nil
		for _, creep in ipairs(creeps) do
			if nearest == nil or creep.dist < nearest then
				nearest = creep.dist
			end
		end
		logState(bot, state, result, nearest, nil)
	end
	return false
end

return X
