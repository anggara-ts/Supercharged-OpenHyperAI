-- Covering an engaged lane ally in the laning phase (#228; rules and evidence: lane_cover_rules.lua). Called from team
-- roam's desire (mode_team_roam_generic.lua) while Fu.IsInLaningPhase(): returns team roam's desire and the enemy hero
-- to attack, and team roam's Think attacks it as its engage target (disables come from the normal cast logic).
-- Logs:
-- [SHy-ROAM] t= <hero> lane-cover ally= enemy= dist= ours= theirs= tower= allyHp= hp= disabled= carry= allyTtd=   start
-- [SHy-ROAM] t= <hero> lane-cover-end why=ally-dead|safe|tower|outnumbered|hp|retreat|far|cap|time secs= ally= allyHp=
--   allyTtd= ours= theirs=   end (outnumbered: also a lost ally, lane_cover_rules.lua AllyLost, game 184)
--   (outnumbered also when team roam's sticky-engage abort drops the target: X.End)
-- [SHy-ROAM] t= <hero> lane-cover-skip why=trade|carry|far|hp|retreat|tower|outnumbered|late ally= enemy= ...  a gate
--   kept the bot out, once per engaged ally per SKIP_GAP s (the "calm" / "dead" reasons print nothing: no engagement
--   to cover; "far" is the carry's shorter reach, the ally list itself is read within ALLY_RADIUS)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_cover_rules")

local X = {}

local SKIP_GAP = 8

local function shortName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and (string.gsub(tostring(name), "npc_dota_hero_", "")) or "?"
end

local function visibleEnemy(unit)
	return Fu.IsValidHero(unit) and unit:CanBeSeen() and not Fu.IsSuspiciousIllusion(unit)
end

-- Enemy heroes near the ally: the count within THEIRS_RADIUS ("theirs"), the count within ENGAGE_RADIUS, the count of
-- those attacking / targeting it, the nearest one attacking / targeting it (or nil), the nearest one within
-- ENGAGE_RADIUS (or nil) and the list of those within ENGAGE_RADIUS.
local function enemiesNear(ally)
	local theirs, near, attackers = 0, 0, 0
	local attacker, attackerDist, nearest, nearestDist = nil, math.huge, nil, math.huge
	local nearList = {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if visibleEnemy(enemy) then
			local dist = GetUnitToUnitDistance(ally, enemy)
			if dist <= Rules.THEIRS_RADIUS then
				theirs = theirs + 1
			end
			if dist <= Rules.ENGAGE_RADIUS then
				near = near + 1
				nearList[#nearList + 1] = enemy
				if dist < nearestDist then
					nearest, nearestDist = enemy, dist
				end
				local okT, target = pcall(function()
					return enemy:GetAttackTarget()
				end)
				if okT and target == ally then
					attackers = attackers + 1
					if dist < attackerDist then
						attacker, attackerDist = enemy, dist
					end
				end
			end
		end
	end
	return theirs, near, attackers, attacker, nearest, nearList
end

-- Seconds until the ally dies to the enemy heroes near it (their estimated damage over TTD_WINDOW s, spells
-- included), or nil when none is read.
local TTD_WINDOW = 5
local function allyTimeToDie(ally, nearList)
	if #nearList == 0 then
		return nil
	end
	local ok, damage = pcall(Fu.GetTotalEstimatedDamageToTarget, nearList, ally)
	if not ok or type(damage) ~= "number" or damage <= 0 then
		return nil
	end
	return ally:GetHealth() / (damage / TTD_WINDOW)
end

-- The ally is stunned, rooted or hexed (a real fight: cover it).
local function allyDisabled(ally)
	local ok, disabled = pcall(function()
		return Fu.IsHardDisabled(ally) or ally:IsRooted() or ally:IsStunned()
	end)
	return ok and disabled == true
end

-- Our heroes within radius of the ally (the ally counted), plus the bot when it is not among them.
local function oursNear(bot, ally, radius)
	local count, botCounted = 0, false
	for _, hero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if Fu.IsValidHero(hero) and not hero:IsIllusion() and GetUnitToUnitDistance(ally, hero) <= radius then
			count = count + 1
			if hero == bot then
				botCounted = true
			end
		end
	end
	if not botCounted then
		count = count + 1
	end
	return count
end

-- A tower (tiers 1-3) of team within radius of any of the units.
local function towerNear(team, radius, unitA, unitB)
	for towerId = 0, 8 do
		local tower = GetTower(team, towerId)
		if tower ~= nil and tower:IsAlive() then
			if GetUnitToUnitDistance(unitA, tower) <= radius then
				return true
			end
			if unitB ~= nil and GetUnitToUnitDistance(unitB, tower) <= radius then
				return true
			end
		end
	end
	return false
end

local function arriveSecs(bot, enemy)
	local reach = GetUnitToUnitDistance(bot, enemy) - bot:GetAttackRange()
	return math.max(0, reach) / math.max(100, bot:GetCurrentMovementSpeed())
end

-- The facts about one ally for the rules.
local function read(bot, ally)
	local theirs, near, attackers, attacker, nearest, nearList = enemiesNear(ally)
	local okHit, recentlyHit = pcall(function()
		return ally:WasRecentlyDamagedByAnyHero(Rules.HIT_SECS)
	end)
	recentlyHit = okHit and recentlyHit == true
	local allyHp = Fu.GetHP(ally)
	local enemy = attacker or nearest
	if enemy == nil then
		-- Nobody near the ally: no need for the allied-hero and tower scans.
		return {
			hp = Fu.GetHP(bot),
			allyDist = GetUnitToUnitDistance(bot, ally),
			allyAlive = ally:IsAlive(),
			engaged = false,
			ours = 1,
			theirs = 0,
			allyHp = allyHp,
		},
			nil
	end
	local engaged = Rules.Engaged(attacker ~= nil, recentlyHit, allyHp, near)
	local disabled = allyDisabled(ally)
	-- On the ally: those attacking it, or every one near it when it was hit (spells set no attack target).
	local onAlly = recentlyHit and math.max(attackers, near) or attackers
	return {
		hp = Fu.GetHP(bot),
		retreating = Fu.IsRetreating(bot),
		burstBack = bot._burstBack ~= nil,
		allyDist = GetUnitToUnitDistance(bot, ally),
		allyAlive = ally:IsAlive(),
		engaged = engaged,
		fight = Rules.Fight(engaged, allyHp, disabled, onAlly),
		disabled = disabled,
		carry = Fu.GetPosition(bot) == 1,
		ours = oursNear(bot, ally, Rules.OURS_RADIUS),
		theirs = theirs,
		towerNear = towerNear(GetTeam(), Rules.TOWER_RADIUS, ally),
		dive = towerNear(GetOpposingTeam(), Rules.DIVE_RADIUS, bot, enemy),
		allyHp = allyHp,
		arriveSecs = arriveSecs(bot, enemy),
		allyTtd = allyTimeToDie(ally, nearList),
	},
		enemy
end

local function log(bot, fmt, ...)
	pcall(print, string.format("[SHy-ROAM] t=%.0f %s " .. fmt, DotaTime(), shortName(bot), ...))
end

local function ttdText(ttd)
	return ttd ~= nil and string.format("%.1f", math.min(ttd, 99)) or "-"
end

-- s: the last facts read (nil when the ally could not be read).
local function finish(bot, state, why, s)
	log(
		bot,
		"lane-cover-end why=%s secs=%.1f ally=%s allyHp=%.2f allyTtd=%s ours=%d theirs=%d",
		why,
		DotaTime() - state.since,
		shortName(state.ally),
		s ~= nil and s.allyHp or 0,
		ttdText(s ~= nil and s.allyTtd or nil),
		s ~= nil and s.ours or 0,
		s ~= nil and s.theirs or 0
	)
	bot._laneCover = nil
	bot._laneCoverRearmAt = DotaTime() + Rules.REARM_SECS
end

-- Ends a running cover from outside (team roam's sticky-engage abort dropped its target).
function X.End(bot, why)
	if bot._laneCover ~= nil then
		finish(bot, bot._laneCover, why)
	end
end

-- Team roam's desire for a cover this think, and the enemy hero to attack; 0 and nil when no cover runs.
function X.Desire(bot)
	local now = DotaTime()
	local state = bot._laneCover
	if not Fu.IsInLaningPhase() or not bot:IsAlive() then
		if state ~= nil then
			finish(bot, state, "time")
		end
		return 0, nil
	end
	if state ~= nil then
		local ally = state.ally
		if not Fu.IsValidHero(ally) or not ally:IsAlive() then
			finish(bot, state, "ally-dead")
			return 0, nil
		end
		local s, enemy = read(bot, ally)
		if s.engaged then
			state.safeSince = nil
		elseif state.safeSince == nil then
			state.safeSince = now
		end
		s.since = now - state.since
		s.safeFor = state.safeSince ~= nil and now - state.safeSince or 0
		local why = Rules.Keep(s)
		if why ~= nil then
			finish(bot, state, why, s)
			return 0, nil
		end
		if visibleEnemy(enemy) then
			state.enemy = enemy
		end
		if not visibleEnemy(state.enemy) then
			return 0, nil
		end
		return Rules.DESIRE, state.enemy
	end
	-- No cover runs: the nearest engaged ally within ALLY_RADIUS, one in a real fight (Rules.Fight) before one in a
	-- harass trade (not right after a cover ended).
	if now < (bot._laneCoverRearmAt or -math.huge) then
		return 0, nil
	end
	local best, bestFacts, bestEnemy, bestDist, bestFight = nil, nil, nil, math.huge, false
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, Rules.ALLY_RADIUS, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			local s, enemy = read(bot, ally)
			if s.engaged and enemy ~= nil then
				local fight = s.fight == true
				if (fight and not bestFight) or (fight == bestFight and s.allyDist < bestDist) then
					best, bestFacts, bestEnemy, bestDist, bestFight = ally, s, enemy, s.allyDist, fight
				end
			end
		end
	end
	if best == nil then
		return 0, nil
	end
	local ok, why = Rules.Start(bestFacts)
	if not ok then
		local key = shortName(best) .. ":" .. tostring(why)
		if why ~= "calm" and why ~= "dead" then
			if bot._laneCoverSkipKey ~= key or now >= (bot._laneCoverSkipAt or -math.huge) then
				bot._laneCoverSkipKey, bot._laneCoverSkipAt = key, now + SKIP_GAP
				log(
					bot,
					"lane-cover-skip why=%s ally=%s enemy=%s dist=%d ours=%d theirs=%d tower=%s allyHp=%.2f hp=%.2f disabled=%s allyTtd=%s arrive=%.1f",
					why,
					shortName(best),
					shortName(bestEnemy),
					math.floor(bestFacts.allyDist),
					bestFacts.ours,
					bestFacts.theirs,
					tostring(bestFacts.towerNear),
					bestFacts.allyHp,
					bestFacts.hp,
					tostring(bestFacts.disabled),
					ttdText(bestFacts.allyTtd),
					bestFacts.arriveSecs or 0
				)
			end
		end
		return 0, nil
	end
	bot._laneCover = { ally = best, enemy = bestEnemy, since = now }
	log(
		bot,
		"lane-cover ally=%s enemy=%s dist=%d ours=%d theirs=%d tower=%s allyHp=%.2f hp=%.2f disabled=%s carry=%s allyTtd=%s",
		shortName(best),
		shortName(bestEnemy),
		math.floor(bestFacts.allyDist),
		bestFacts.ours,
		bestFacts.theirs,
		tostring(bestFacts.towerNear),
		bestFacts.allyHp,
		bestFacts.hp,
		tostring(bestFacts.disabled),
		tostring(bestFacts.carry),
		ttdText(bestFacts.allyTtd)
	)
	return Rules.DESIRE, bestEnemy
end

return X
