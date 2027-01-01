-- Retreat mode. Also pulls a bot off a wisdom-shrine walk that has become dangerous.
local Retreat = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local RetreatRules = require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
local DiveRules = require(GetScriptDirectory() .. "/lib/systems/dive_rules")
-- The shared dive rule (#12): a healthy bot may finish a nearly dead lone hero under a T1 / T2. On the module table: this
-- file gets no new top-level local.
Retreat.TowerDive = require(GetScriptDirectory() .. "/lib/systems/tower_dive")
-- Perf.Step (#543): names the steps of GetDesire in [SHy-PERFALL] kind=detail. On the table: no new top-level local.
Retreat.Step = require(GetScriptDirectory() .. "/lib/systems/perf").Step
local bot = GetBot()
local hpRatio, mpRatio, botName, botHealth, healthRegen, manaRegen, botLocation, botTarget
local botLevel, activeMode
local allyHeroes, enemyHeroes
local loneDruidAegisAt = 0
local runStartTime = 0
local runDuration = 0
local allyAncient, enemyAncient
local nearby = {
	allyHeroes = {},
	enemyHeroes = {},
	enemyNearbyExtra = 0,
	allyNearbyExtra = 0,
	allyTowers1200 = nil,
	enemyTowers1200 = nil,
	enemyLaneCreeps1200 = nil,
	aegisNearby1200 = false,
}
local function isAegisNearby(radius)
	for _, droppedItem in pairs(GetDroppedItemList()) do
		if
			droppedItem
			and droppedItem.item:GetName() == "item_aegis"
			and GetUnitToLocationDistance(bot, droppedItem.location) < radius
		then
			return true
		end
	end
	return false
end
local function RefreshNearby()
	nearby.allyHeroes, nearby.enemyHeroes = {}, {}
	nearby.enemyNearbyExtra, nearby.allyNearbyExtra = 0, 0
	nearby.allyTowers1200 = bot:GetNearbyTowers(1200, false)
	nearby.enemyTowers1200 = bot:GetNearbyTowers(1200, true)
	nearby.enemyLaneCreeps1200 = bot:GetNearbyLaneCreeps(1200, true)
	local allUnits = Fu.UnitScan.ForRetreat(bot)
	for _, unit in pairs(allUnits) do
		if
			Fu.IsValid(unit)
			-- Nothing beyond 1600 counts below (heroes within 1600, the rest within 1200), so the distance is read
			-- first: the name and five modifier reads ran for every unit on the map on every retreat desire (#52:
			-- retreat.GetDesire was the biggest cost after the item think in games 059 and 062, 38s and 37s).
			and GetUnitToUnitDistance(bot, unit) <= 1600
			and unit:GetTeam() ~= TEAM_NEUTRAL
			and unit:GetTeam() ~= TEAM_NONE
			and not string.find(unit:GetUnitName(), "lone_druid_bear")
			and not unit:HasModifier("modifier_necrolyte_reapers_scythe")
			and not unit:HasModifier("modifier_dazzle_nothl_projection_physical_body_debuff")
			and not unit:HasModifier("modifier_skeleton_king_reincarnation_scepter_active")
			and not unit:HasModifier("modifier_item_helm_of_the_undying_active")
			and not unit:HasModifier("modifier_teleporting")
		then
			if
				Fu.IsValidHero(unit)
				and GetUnitToUnitDistance(bot, unit) <= 1600
				and (Fu.IsSuspiciousIllusion(unit) and unit:HasModifier("modifier_arc_warden_tempest_double") or not Fu.IsSuspiciousIllusion(
					unit
				))
				and not Fu.IsMeepoClone(unit)
			then
				if GetTeam() == unit:GetTeam() then
					table.insert(nearby.allyHeroes, unit)
				else
					table.insert(nearby.enemyHeroes, unit)
				end
			end
			if Fu.IsInRange(bot, unit, 1200) then
				local unitName = unit:GetUnitName()
				if bot:GetTeam() ~= unit:GetTeam() then
					if
						string.find(unitName, "warlock_golem")
						or string.find(unitName, "tombstone")
						or string.find(unitName, "npc_dota_phoenix_sun")
					then
						nearby.enemyNearbyExtra = nearby.enemyNearbyExtra + 1
					end
					if string.find(unitName, "tower") then
						local towerDamage = bot:GetActualIncomingDamage(
							unit:GetAttackDamage() * unit:GetAttackSpeed() * 5.0,
							DAMAGE_TYPE_PHYSICAL
						) - healthRegen * 5.0
						if towerDamage / botHealth >= 0.5 then
							nearby.enemyNearbyExtra = nearby.enemyNearbyExtra + 1
						end
					end
				else
					if string.find(unitName, "npc_dota_phoenix_sun") then
						nearby.allyNearbyExtra = nearby.allyNearbyExtra + 1
					end
				end
			end
		end
	end
	nearby.aegisNearby1200 = isAegisNearby(1200)
	return nearby
end
-- Which return in GetDesireHelper decided the retreat desire (its line number in this file),
-- for [SHy-RETREAT] below.
local retreatLine = 0
local function RetreatTag(line, desire)
	retreatLine = line
	return desire
end
-- An ancient-stand buyback keeps the stand (#294, game 243 t=3884-3892; LastStandRules.BuybackStand). The buyback
-- (ability_item_usage_generic.lua) stamps bot._buybackStand; this tick, once per think at any HP (GetDesireHelper, before
-- the hard retreat), ends it when the base siege clears (Fu.Utils.GameStates.baseSiege, Defend.GetBaseSiege), the HP
-- falls under the last stand's hurt line (a death since the last tick counts as 0 HP) or BUYBACK_STAND_SECONDS pass.
-- Line, once per stand: [SHy-RETREAT] buyback-stand-end why=siege-clear|hp|timeout age= hp=.
Retreat.LastStandRules = require(GetScriptDirectory() .. "/lib/systems/last_stand_rules")
function Retreat.BuybackStandTick()
	local stand = bot._buybackStand
	if stand == nil then
		return
	end
	local now = DotaTime()
	local states = Fu.Utils.GameStates
	local siege = states ~= nil and states.baseSiege or nil
	local hp = Fu.GetHP(bot)
	if stand.tickAt ~= nil and (bot._retreatDeadAt or -999) > stand.tickAt then
		hp = 0
	end
	local hold, why, left =
		Retreat.LastStandRules.BuybackStand(stand.at, now, siege ~= nil and now - (siege.at or -999) or nil, hp)
	stand.tickAt, stand.hold, stand.left, stand.siege = now, hold, left, siege ~= nil and siege.n or 0
	if hold then
		return
	end
	bot._buybackStand = nil
	pcall(
		print,
		string.format(
			"[SHy-RETREAT] t=%.0f %s buyback-stand-end why=%s age=%.0f hp=%.2f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(why),
			now - stand.at,
			hp
		)
	)
end
-- Whether the stand holds this think (the tick above ran and said so). Asked by the hard retreat only (AncientLastStand,
-- both call sites), whose healthy-HP rules it switches off; rule= names that check (hard-retreat, or hard-retreat-held
-- for a hold already running). The 350 / 360 skips print their own ancient-last-stand retreat-skip= line. Both call sites
-- ask only from 40% HP (hpRatio >= 0.4, as for the Ancient's own last stand): under 40% the hard retreat runs again, and
-- the stand itself ends under the hurt line (35%).
-- Line: [SHy-RETREAT] buyback-stand-hold why=ancient-stand left= hp= enemies= siege= rule=, at most every 5 s.
function Retreat.BuybackStandHolds()
	local stand = bot._buybackStand
	local now = DotaTime()
	if stand == nil or not stand.hold or now - (stand.tickAt or -999) > 1 then
		return false
	end
	if now >= (bot._buybackStandLogAt or -999) then
		bot._buybackStandLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s buyback-stand-hold why=ancient-stand left=%.0f hp=%.2f enemies=%d siege=%d rule=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				stand.left or 0,
				Fu.GetHP(bot),
				#(nearby.enemyHeroes or {}),
				stand.siege or 0,
				bot._hardRetreatUntil ~= nil and "hard-retreat-held" or "hard-retreat"
			)
		)
	end
	return true
end
-- Our Ancient is being fought over: enemy heroes seen within 1600 of it while it is hurt
-- (under 95%) or both T4s are gone. Game 036, 55:00-55:28: Slark and Ogre left at full HP on
-- low mana (tag 350) and the Ancient went from 0.77 to 0.13 with all five Radiant alive.
-- Or a bot that bought back for it (Retreat.BuybackStandHolds, #294) while the base siege lasts.
local function AncientLastStand()
	local ancient = GetAncient(GetTeam())
	if ancient == nil or not ancient:IsAlive() then
		return false
	end
	if ancient:GetHealth() >= 0.95 * ancient:GetMaxHealth() then
		for _, towerId in ipairs({ TOWER_BASE_1, TOWER_BASE_2 }) do
			local tower = GetTower(GetTeam(), towerId)
			if tower ~= nil and tower:IsAlive() then
				return Retreat.BuybackStandHolds()
			end
		end
	end
	return #(Fu.GetEnemiesNearLoc(ancient:GetLocation(), 1600) or {}) >= 1 or Retreat.BuybackStandHolds()
end
local function LastStandLog(skipped)
	if DotaTime() >= (bot._lastStandLogAt or -999) then
		bot._lastStandLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s ancient-last-stand retreat-skip=%s hp=%.2f mp=%.2f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				skipped,
				Fu.GetHP(bot),
				Fu.GetMP(bot)
			)
		)
	end
end
-- Valve's built-in evasive mode switches this retreat logic off (tag 142). Game 036: 30 of 50
-- Radiant deaths ended in it, 0 of 47 Dire. Log what is around the bot when it starts, to find
-- the trigger. No behaviour change.
-- Is a linear projectile / avoidance zone ours? Game 037: the log listed allied Earthbind and
-- Impale. true = allied, false = enemy, nil = unknown (kept, marked "?").
local function IsAlliedSource(source)
	local caster = source.caster
	if caster ~= nil and caster.GetTeam ~= nil then
		local ok, team = pcall(caster.GetTeam, caster)
		if ok and team ~= nil then
			return team == GetTeam()
		end
	end
	local playerId = source.playerid or source.player
	if type(playerId) == "number" and playerId >= 0 then
		return GetTeamForPlayer(playerId) == GetTeam()
	end
	-- Field names above are not verified for linear projectiles. Ability names start with the
	-- hero name (meepo_earthbind, lion_impale): match them against our heroes.
	local abilityName = source.ability ~= nil and source.ability:GetName() or nil
	if abilityName ~= nil then
		for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
			if Fu.IsValid(ally) then
				local short = string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")
				if string.sub(abilityName, 1, #short + 1) == short .. "_" then
					return true
				end
			end
		end
	end
	return nil
end
local function LogEvasiveEntry()
	local now = DotaTime()
	local evasiveSince = bot._evasiveSince
	bot._evasiveSince = now
	if evasiveSince ~= nil and now - evasiveSince < 1.0 then
		return
	end
	if now < (bot._evasiveLogAt or -999) then
		return
	end
	-- Game 037: 57 of 261 entries were printed at respawn (foes empty, hp=1.00): the active mode
	-- still reads evasive from before the death. Nothing within 2s of a death or a respawn.
	if now - math.max(bot._retreatDeadAt or -999, bot._retreatResumeAt or -999) < 2 then
		return
	end
	bot._evasiveLogAt = now + 3
	local enemyNames, castingNames = {}, {}
	for _, enemyHero in pairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) then
			local heroName = (string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", ""))
			enemyNames[#enemyNames + 1] = heroName
			local okAbility, activeAbility = pcall(function()
				return enemyHero:GetCurrentActiveAbility()
			end)
			if okAbility and activeAbility ~= nil then
				castingNames[#castingNames + 1] = heroName .. ":" .. tostring(activeAbility:GetName())
			end
		end
	end
	local trackingNames = {}
	local okTracking, trackingProjectiles = pcall(function()
		return bot:GetIncomingTrackingProjectiles()
	end)
	for _, projectile in pairs(okTracking and trackingProjectiles or {}) do
		if projectile ~= nil and not projectile.is_attack and IsAlliedSource(projectile) ~= true then
			local casterName = projectile.caster ~= nil
					and (string.gsub(projectile.caster:GetUnitName(), "npc_dota_hero_", ""))
				or "?"
			trackingNames[#trackingNames + 1] = casterName
				.. ":"
				.. (projectile.ability ~= nil and projectile.ability:GetName() or "?")
		end
	end
	local linearNames = {}
	local okLinear, linearProjectiles = pcall(GetLinearProjectiles)
	for _, projectile in pairs(okLinear and linearProjectiles or {}) do
		if
			projectile ~= nil
			and projectile.location ~= nil
			and GetUnitToLocationDistance(bot, projectile.location) <= 1500
		then
			local allied = IsAlliedSource(projectile)
			if allied ~= true then
				linearNames[#linearNames + 1] = (projectile.ability ~= nil and projectile.ability:GetName() or "?")
					.. (allied == nil and "?" or "")
			end
		end
	end
	local zoneNames = {}
	local okZones, avoidanceZones = pcall(GetAvoidanceZones)
	for _, zone in pairs(okZones and avoidanceZones or {}) do
		if
			zone ~= nil
			and zone.location ~= nil
			and GetUnitToLocationDistance(bot, zone.location) <= (zone.radius or 0) + 300
		then
			local allied = IsAlliedSource(zone)
			if allied ~= true then
				zoneNames[#zoneNames + 1] = (zone.ability ~= nil and zone.ability:GetName() or "?")
					.. "/"
					.. tostring(zone.radius)
					.. (allied == nil and "?" or "")
			end
		end
	end
	if #enemyNames == 0 and #trackingNames == 0 and #linearNames == 0 and #zoneNames == 0 then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-EVASIVE] t=%.0f %s enter hp=%.2f foes=%s casting=%s tracking=%s linear=%s zones=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			Fu.GetHP(bot),
			table.concat(enemyNames, ","),
			table.concat(castingNames, ","),
			table.concat(trackingNames, ","),
			table.concat(linearNames, ","),
			table.concat(zoneNames, ",")
		)
	)
end
local function HeroName()
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end
local function CountRealHeroes(radius, enemy)
	local count = 0
	for _, hero in pairs(bot:GetNearbyHeroes(radius, enemy, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(hero) and not Fu.IsSuspiciousIllusion(hero) and not Fu.IsMeepoClone(hero) then
			count = count + 1
		end
	end
	return count
end
-- Retreat over evasive inside an enemy tower's range in the laning phase (#71, game 071 5:47-5:55: Largo, 58% HP, in
-- Dire's top T1 range and hit by Phantom Assassin, stayed in Valve's evasive mode at 0.60 and died there). Under 60% HP,
-- inside the tower's reach + 100 (LaneTowerRules) and hit there (the tower shoots it, or a hero hit it in the last
-- 1.5s): the same 1.25 desire as OverEvasiveDesire. Held while retreat is the active mode, still in the zone and under
-- 60% HP; once out of the zone the hold ends, so the bot is not sent home. Its own log line: the over-evasive one is
-- muted (OHA_MUTED). [SHy-RETREAT] tower-escape start|hold, at most every 3s.
local function TowerEscapeDesire()
	if not Fu.IsInLaningPhase() then
		bot._towerEscapeUntil = nil
		return 0
	end
	local now = DotaTime()
	local inZone, towerOnMe, towerName, dist, reach = false, false, "-", 0, 0
	for _, tower in pairs(bot:GetNearbyTowers(1200, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local okRange, rawRange = pcall(function()
				return tower:GetAttackRange()
			end)
			local towerReach =
				LaneTowerRules.Reach(okRange and rawRange or nil, tower:GetBoundingRadius(), bot:GetBoundingRadius())
			local towerDist = GetUnitToUnitDistance(bot, tower)
			if LaneTowerRules.InZone(towerDist, towerReach) then
				inZone = true
				towerOnMe = tower:GetAttackTarget() == bot
				towerName = (string.gsub(tower:GetUnitName(), "npc_dota_", ""))
				dist, reach = towerDist, towerReach
				break
			end
		end
	end
	local hp = Fu.GetHP(bot)
	local hit = towerOnMe or bot:WasRecentlyDamagedByAnyHero(1.5)
	local holding = bot._towerEscapeUntil ~= nil and now < bot._towerEscapeUntil and activeMode == BOT_MODE_RETREAT
	local state = LaneTowerRules.TowerEscape(activeMode == BOT_MODE_EVASIVE_MANEUVERS, holding, inZone, hp, hit)
	if state == nil then
		bot._towerEscapeUntil = nil
		return 0
	end
	bot._towerEscapeUntil = now + 3
	if now >= (bot._towerEscapeLogAt or -999) then
		bot._towerEscapeLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-escape %s hp=%.2f towerOnMe=%s hit=%s enemies=%d dist=%d reach=%d tower=%s mode=%d",
				now,
				HeroName(),
				state,
				hp,
				tostring(towerOnMe),
				tostring(hit),
				CountRealHeroes(1200, true),
				math.floor(dist),
				math.floor(reach),
				towerName,
				activeMode or -1
			)
		)
	end
	return BOT_DESIRE_OVERRIDE * 1.25
end
-- Valve's evasive mode turns this file off (tag 142). Game 037: 33 of 52 Radiant deaths ended in it,
-- and those bots lost ground to the fountain in their last 3.5s (retreat deaths gained ~200). Low
-- (under 40%) with enemy heroes near and outnumbered or being hit: retreat above evasive (it reads
-- up to 1.00 as the active mode, and the active mode reads ~10% above its desire: 1.25 clears
-- even a raw 1.00 with that bonus). Held 3s once retreat is the active mode, renewed while under
-- 50% HP with an enemy hero near or a hero hit, so evasive cannot take the next think back.
local function OverEvasiveDesire()
	local now = DotaTime()
	local hp = Fu.GetHP(bot)
	local enemyN = CountRealHeroes(1200, true)
	local allyN = CountRealHeroes(1200, false)
	local hit = bot:WasRecentlyDamagedByAnyHero(1.5)
	local holding = bot._overEvasiveUntil ~= nil and now < bot._overEvasiveUntil and activeMode == BOT_MODE_RETREAT
	local start = activeMode == BOT_MODE_EVASIVE_MANEUVERS and hp < 0.4 and enemyN >= 1 and (enemyN > allyN or hit)
	if start or holding and hp < 0.5 and (enemyN >= 1 or hit) then
		bot._overEvasiveUntil = now + 3
		if now >= (bot._overEvasiveLogAt or -999) then
			bot._overEvasiveLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s over-evasive %s hp=%.2f enemies=%d allies=%d hit=%s mode=%d desire=%.2f",
					now,
					HeroName(),
					start and "start" or "hold",
					hp,
					enemyN,
					allyN,
					tostring(hit),
					activeMode or -1,
					BOT_DESIRE_OVERRIDE * 1.25
				)
			)
		end
		return BOT_DESIRE_OVERRIDE * 1.25
	end
	bot._overEvasiveUntil = nil
	return 0
end
-- Monkey King's Jingu charges heal 20-80% of each hit (game data, lifesteal): like Satanic's Unholy
-- Rage (tag 142), don't back off while they last and he is hitting a hero in an even fight. The
-- override attack mode had this as an attack bonus, but Monkey King does not load that file.
local function JinguFightOn()
	if
		bot:GetUnitName() ~= "npc_dota_hero_monkey_king"
		or not bot:HasModifier("modifier_monkey_king_quadruple_tap_bonuses")
		or Fu.GetHP(bot) <= 0.3
	then
		return false
	end
	local target = bot:GetAttackTarget()
	if
		not Fu.IsValidHero(target)
		or GetUnitToUnitDistance(bot, target) > bot:GetAttackRange() + 150
		or CountRealHeroes(1200, true) > CountRealHeroes(1200, false)
	then
		return false
	end
	if DotaTime() >= (bot._jinguFightLogAt or -999) then
		bot._jinguFightLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-MONKEY_KING] t=%.0f jingu-fight retreat-skip hp=%.2f target=%s charges=%d",
				DotaTime(),
				Fu.GetHP(bot),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				Fu.GetModifierCount(bot, "modifier_monkey_king_quadruple_tap_bonuses")
			)
		)
	end
	return true
end
-- The kill the creep-low rule and the hard retreat let a bot stay for: its own target (not any enemy near) dies to
-- the next hit (Fu.IsOneAutoAttackKill: its hit, or an ally's already in range), and the bot lives until that hit
-- lands (RetreatRules.DiesBeforeFinish). Game 064, 22:23: Alchemist at 18% HP with 5 enemy heroes on him stayed
-- (creep-low-skip why=finish) because Fu.ShouldFinishCommittedKill is true for any enemy within ~1200 one hit
-- kills, with no look at the bot's own HP, and he died the same second. src names the caller in the log.
local function FinishKillExempt(src)
	-- The rupture finish's numbers for HardRetreatDesire's finish-keep line (nil: not this call's answer).
	if src == "hard-retreat" then
		bot._ruptureFinish = nil
	end
	if not Fu.IsValidHero(botTarget) then
		return false
	end
	local attackRange = bot:GetAttackRange() or 150
	local dist = GetUnitToUnitDistance(bot, botTarget)
	-- The reach Fu.ShouldFinishCommittedKill uses.
	local reach = math.max(attackRange + 750, 1100)
	local targetKill = dist <= reach and Fu.IsOneAutoAttackKill(bot, botTarget)
	-- 2026-12-24 decision (#330 question 2): the outnumbered leave also lets the bot finish a target under Bloodseeker's
	-- Rupture that dies to two of its hits (DuelRules.RuptureFinishRead; moving costs the target HP, so the chase is
	-- short). Not for creep-low: creep damage is not in the lives-until-the-hit check below.
	local hits, rupture = 1, false
	if not targetKill and src == "hard-retreat" and dist <= reach and not Fu.IsSuspiciousIllusion(botTarget) then
		local ruptureHits = require(GetScriptDirectory() .. "/lib/systems/duel_rules").RuptureFinishRead(bot, botTarget)
		if ruptureHits ~= nil then
			targetKill, hits, rupture = true, ruptureHits, true
		end
	end
	local now = DotaTime()
	if not targetKill then
		-- Say when the old rule (any enemy near) would have let the bot stay. At most every 5s.
		if hpRatio < 0.6 and now >= (bot._finishDenyLogAt or -999) and Fu.ShouldFinishCommittedKill(bot, botTarget) then
			bot._finishDenyLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s finish-denied why=not-target src=%s hp=%.2f target=%s",
					now,
					HeroName(),
					src,
					hpRatio,
					(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", ""))
				)
			)
		end
		return false
	end
	-- Until the hit lands: one attack interval per hit (two for the rupture finish), the projectile's flight, and the
	-- walk into range. The cap grows with the hits, so two hits are not read as one.
	local hitTime = (bot:GetSecondsPerAttack() or 1.7) * hits
	local projectileSpeed = bot:GetAttackProjectileSpeed() or 0
	if attackRange > 300 and projectileSpeed > 0 then
		hitTime = hitTime + math.min(dist, attackRange) / projectileSpeed
	end
	if dist > attackRange then
		hitTime = hitTime + (dist - attackRange) / math.max(100, bot:GetCurrentMovementSpeed() or 300)
	end
	hitTime = math.min(hitTime, 3.0 * hits)
	local hitting, incoming = 0, 0
	for _, enemyHero in pairs(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and bot:WasRecentlyDamagedByHero(enemyHero, 1.0)
		then
			hitting = hitting + 1
			incoming = incoming + (enemyHero:GetEstimatedDamageToTarget(true, bot, hitTime, DAMAGE_TYPE_ALL) or 0)
		end
	end
	local diesFirst, why = RetreatRules.DiesBeforeFinish(hpRatio, botHealth, hitting, incoming)
	if diesFirst then
		if now >= (bot._finishDenyLogAt or -999) then
			bot._finishDenyLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s finish-denied why=%s src=%s hp=%.2f health=%d hitting=%d incoming=%d hitTime=%.1f target=%s hits=%d",
					now,
					HeroName(),
					why,
					src,
					hpRatio,
					math.floor(botHealth or 0),
					hitting,
					math.floor(incoming),
					hitTime,
					(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
					hits
				)
			)
		end
		return false
	end
	-- The rupture finish counts as a free kill; HardRetreatDesire logs it when it turned a leave off.
	if rupture then
		bot._ruptureFinish = { hits = hits, dist = dist, hitTime = hitTime, hitting = hitting, incoming = incoming }
	end
	return true
end
-- Alone / outnumbered after enemy backup: hard retreat so sticky engage cannot win.
-- It returned 0.7 (BOT_MODE_DESIRE_ABSOLUTE) while attack sits at 0.95, so it never won a
-- fight (game 036: 28 deaths straight out of attack mode). Below 60% HP it returns 0.98,
-- like the disarmed rule; above that it stays 0.7. Not while defending our Ancient.
-- It applied only while attack/roam was the active mode, so once it won, retreat dropped and
-- attack won back (game 037, Kez t=2319-2332: attack 0.65 / retreat 0.98, 29 changes in 13s).
-- Now held for 3s while retreat is active, renewed while still outnumbered under 70% HP.
-- Returns desire, tag (201 start, 202 held).
-- Time to die, shadow mode (#12): LOG ONLY, no behaviour. Games 048-050: 86 of 208 deaths came straight out of
-- attack mode, median HP 71% 3.5s before, losing ~20% of max HP per second; the head-count rule above never saw
-- them (game 050, 17:35: Weaver stayed in attack from 40% to 4%, 3 against 2-3). For a bot in a fight that the
-- head count calls even: the enemy heroes whose attack target is this bot, their attack damage over the next 3.5s
-- (minus the time to get in range), through this bot's armour; time to die = HP / that rate. Printed when under
-- 5s and the bot was hit in the last second, so a game can show which window would have saved whom
-- ([SHy-DEATH] within 5s of a line, or a death from attack mode with no line).
local function TimeToDieShadow(attacking, outnumbered, alliesNearby, enemiesNearby)
	local now = DotaTime()
	local hp = bot:GetHealth()
	local hist = bot._ttdHp
	if hist == nil or now - hist.at >= 1 then
		bot._ttdHp = { hp = hp, at = now, prev = hist ~= nil and hist.hp or hp }
		hist = bot._ttdHp
	end
	if not attacking or outnumbered or now < (bot._ttdLogAt or -999) or not bot:WasRecentlyDamagedByAnyHero(1.0) then
		return
	end
	local window = 3.5
	local raw, attackers = 0, 0
	for _, enemy in pairs(bot:GetNearbyHeroes(1400, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) and enemy:GetAttackTarget() == bot then
			local reach = math.max(0, GetUnitToUnitDistance(enemy, bot) - enemy:GetAttackRange())
				/ math.max(1, enemy:GetCurrentMovementSpeed())
			raw = raw
				+ enemy:GetAttackDamage() * math.max(0, window - reach) / math.max(0.1, enemy:GetSecondsPerAttack())
			attackers = attackers + 1
		end
	end
	if attackers == 0 then
		return
	end
	local real = bot:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
	local timeToDie = real > 0 and hp / (real / window) or 99
	if timeToDie < 5 then
		bot._ttdLogAt = now + 2
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s burst-would ttd=%.1f attackers=%d dmg=%d hp=%.2f lost1s=%.2f allies=%d enemies=%d mode=%d",
				now,
				HeroName(),
				timeToDie,
				attackers,
				math.floor(real),
				hpRatio,
				(math.max(hist.hp, hist.prev) - hp) / math.max(1, bot:GetMaxHealth()),
				alliesNearby,
				enemiesNearby,
				activeMode
			)
		)
	end
end
-- #330 item 93 (2026-12-28 decision): the deep-base sure-kill stay (RetreatRules.OutnumberedLeave why=sure-kill) and
-- its result. [SHy-RETREAT] deep-base-stay why=sure-kill, once per stay (a new one opens only after the last one's
-- result); then, DEEP_STAY_RESULT_SECONDS later, deep-base-stay-result result=kill|died|neither kill=1|0 killIn= diedIn=
-- (seconds after the stay, -1: did not happen; RetreatRules.DeepStayResult). The target's death is read by player ID,
-- so a target out of sight still counts.
function Retreat.DeepStayOpen(now, target, toKill, toDie, allies, visible, hp)
	if bot._deepBaseStay ~= nil then
		return false
	end
	local okId, targetId = pcall(function()
		return target:GetPlayerID()
	end)
	local targetName = (string.gsub(target:GetUnitName() or "?", "npc_dota_hero_", ""))
	bot._deepBaseStay = {
		at = now,
		targetId = okId and targetId or nil,
		targetName = targetName,
		toKill = toKill,
		toDie = toDie,
	}
	pcall(
		print,
		string.format(
			"[SHy-RETREAT] t=%.0f %s deep-base-stay why=sure-kill toKill=%.1f toDie=%.1f target=%s targetHp=%.2f allies=%d visible=%d hp=%.2f",
			now,
			HeroName(),
			toKill or -1,
			toDie or -1,
			targetName,
			target:GetHealth() / math.max(1, target:GetMaxHealth()),
			allies or -1,
			visible or -1,
			hp or -1
		)
	)
	return true
end

-- Every think (mode_retreat_generic.lua GetDesire, ahead of its early returns and while dead) when a stay is open.
function Retreat.DeepStaySettle(now)
	local stay = bot._deepBaseStay
	local targetAlive = nil
	if stay.targetId ~= nil then
		local okAlive, alive = pcall(IsHeroAlive, stay.targetId)
		if okAlive then
			targetAlive = alive and true or false
		end
	end
	local result = RetreatRules.DeepStayResult(stay, now, bot:IsAlive(), targetAlive)
	if result == nil then
		return nil
	end
	bot._deepBaseStay = nil
	pcall(
		print,
		string.format(
			"[SHy-RETREAT] t=%.0f %s deep-base-stay-result result=%s kill=%d killIn=%.1f diedIn=%.1f target=%s toKill=%.1f toDie=%.1f hp=%.2f",
			now,
			HeroName(),
			result,
			stay.killAt ~= nil and 1 or 0,
			stay.killAt ~= nil and stay.killAt - stay.at or -1,
			stay.diedAt ~= nil and stay.diedAt - stay.at or -1,
			stay.targetName or "?",
			stay.toKill or -1,
			stay.toDie or -1,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth())
		)
	)
	return result
end

local function HardRetreatDesire(lastStand)
	-- A fight one of ours just opened (#228, open_fight.lua): who is in it, the opener too, does not leave it for being
	-- outnumbered. The rules below count a stunned hero as a head (game 253 t=2353: Earthshaker left his own slam).
	Retreat.OpenFight = Retreat.OpenFight or require(GetScriptDirectory() .. "/lib/systems/open_fight")
	if Retreat.OpenFight.Joins(bot) or lastStand then
		bot._hardRetreatUntil = nil
		return 0, 201
	end
	local now = DotaTime()
	-- Allies: every allied hero near us except illusions, Meepo clones included (Fu.GetAllyCount drops the
	-- clones, so a Meepo with 3 bodies counted as alone).
	local alliesNearby = 0
	for _, ally in pairs(bot:GetNearbyHeroes(1400, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			alliesNearby = alliesNearby + 1
		end
	end
	alliesNearby = math.max(1, alliesNearby)
	local enemiesNearby = Fu.GetEnemyCount(bot, 1400)
	local lastSeen = Fu.GetLastSeenEnemiesNearLoc and Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 2000) or {}
	-- Bex only (bot._bexMadOut, hero_bex.lua): enemies Mad on their own team, or turned within 2s by her Mass, are not
	-- fighting her (game 133, 15:50).
	local madOut = bot._bexMadOut
	local madCount = madOut ~= nil and now - madOut.at < 1 and madOut.n or 0
	enemiesNearby = math.max(0, enemiesNearby - madCount)
	if madCount > 0 then
		local kept = {}
		for i = 1, math.max(0, #lastSeen - madCount) do
			kept[i] = lastSeen[i]
		end
		lastSeen = kept
	end
	local pressure = math.max(enemiesNearby, #lastSeen)
	local freeKill = FinishKillExempt("hard-retreat")
	local stronger = Fu.WeAreStronger(bot, 1400)
	local hit = bot:WasRecentlyDamagedByAnyHero(2.0)
	local outnumbered =
		RetreatRules.HardRetreatOutnumbered(alliesNearby, enemiesNearby, #lastSeen, hpRatio, hit, stronger)
	-- #317 diagnostic: a laning bot alone against 3+ enemy heroes (in sight or seen lately) before it is hit
	-- (RetreatRules.LaneLoneThree). [SHy-RETREAT] t= <hero> lane-lone-three visible= seen= hp= outnumbered=, every 5 s per
	-- bot; the counts are the ones above, no new scan.
	if
		RetreatRules.LaneLoneThree(activeMode == BOT_MODE_LANING, now, alliesNearby, pressure, hit)
		and now >= (bot._laneLoneThreeLogAt or -999)
	then
		bot._laneLoneThreeLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s lane-lone-three visible=%d seen=%d hp=%.2f outnumbered=%s",
				now,
				HeroName(),
				enemiesNearby,
				#lastSeen,
				hpRatio,
				tostring(outnumbered)
			)
		)
	end
	-- 2026-12-24 decision (#330 question 2): the rupture finish (FinishKillExempt) turned off an outnumbered leave or its
	-- hold. [SHy-RETREAT] t= <hero> finish-keep why=rupture src=hard-retreat off=leave|hold hits= target= targetHp=
	-- dist= hitTime= hitting= incoming= allies= visible= pressure= hp=, every 3 s per bot.
	if
		freeKill
		and bot._ruptureFinish ~= nil
		and (outnumbered or bot._outnumberedLeaveUntil ~= nil)
		and now >= (bot._ruptureKeepLogAt or -999)
	then
		bot._ruptureKeepLogAt = now + 3
		local finish = bot._ruptureFinish
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s finish-keep why=rupture src=hard-retreat off=%s hits=%d target=%s targetHp=%.2f dist=%d hitTime=%.1f hitting=%d incoming=%d allies=%d visible=%d pressure=%d hp=%.2f",
				now,
				HeroName(),
				bot._outnumberedLeaveUntil ~= nil and "hold" or "leave",
				finish.hits,
				(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
				botTarget:GetHealth() / math.max(1, botTarget:GetMaxHealth()),
				math.floor(finish.dist),
				finish.hitTime,
				finish.hitting,
				math.floor(finish.incoming),
				alliesNearby,
				enemiesNearby,
				pressure,
				hpRatio
			)
		)
	end
	-- A healthy break-off over attack (RetreatRules.OutnumberedLeave, below) keeps going for its 3s while the enemy
	-- still outnumbers the bot, seen or last seen, unless a kill turns up: the healthy rule needs a hit in the last
	-- 2s and two more enemies seen, and both lapse as soon as the bot walks off, which gave attack the fight back.
	-- A hero hit renews the 3s. Game 104 fix (#330 item 30): past the 3s it goes on in 1s steps, up to 9s from the leave,
	-- while they still outnumber us and our side is not stronger (RetreatRules.LeaveHoldKeep; Spirit Breaker 18:36 left,
	-- then attacked again at 18:39). [SHy-RETREAT] leave-hold-extend, at most every 3s.
	if bot._outnumberedLeaveUntil ~= nil then
		-- Game 241 fix (33:31): the bot's own duel read (duel_rules.lua keeps it as bot._duelHeld; not recomputed
		-- here). A clear take on a target in reach, with no more enemies in sight than ours, ends the hold
		-- (RetreatRules.DuelTakeEndsHold; leave-hold-end why=duel-take).
		local duelRead = nil
		local held = bot._duelHeld
		if held ~= nil and held.verdict == "take" and Fu.IsValidHero(held.target) and held.target:CanBeSeen() then
			duelRead = {
				take = true,
				age = now - (held.at or -math.huge),
				toKill = held.toKill,
				toDie = held.toDie,
				inReach = GetUnitToUnitDistance(bot, held.target) <= (bot:GetAttackRange() or 150) + 300,
			}
		end
		local keepLeave, leaveUntil, keepWhy = RetreatRules.LeaveHoldKeep(
			now,
			bot._outnumberedLeaveUntil,
			bot._outnumberedLeaveAt,
			freeKill,
			stronger,
			pressure,
			alliesNearby,
			hit,
			enemiesNearby,
			duelRead
		)
		if keepLeave then
			bot._outnumberedLeaveUntil = leaveUntil
			if keepWhy == "extended" and now >= (bot._leaveExtendLogAt or -999) then
				bot._leaveExtendLogAt = now + 3
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s leave-hold-extend pressure=%d visible=%d allies=%d age=%.1f hp=%.2f mode=%d",
						now,
						HeroName(),
						pressure,
						enemiesNearby,
						alliesNearby,
						now - (bot._outnumberedLeaveAt or now),
						hpRatio,
						activeMode or -1
					)
				)
			end
			return RetreatRules.OUTNUMBERED_LEAVE_DESIRE, 202
		end
		-- Game 105 fix (#330): the hold's end and why, once per leave (Huskar 30:35: it ended about 2s in with no line).
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s leave-hold-end why=%s pressure=%d visible=%d allies=%d age=%.1f left=%.1f hit=%s stronger=%s hp=%.2f mode=%d",
				now,
				HeroName(),
				tostring(keepWhy),
				pressure,
				enemiesNearby,
				alliesNearby,
				now - (bot._outnumberedLeaveAt or now),
				bot._outnumberedLeaveUntil - now,
				tostring(hit),
				tostring(stronger),
				hpRatio,
				activeMode or -1
			)
		)
		bot._outnumberedLeaveUntil = nil
		bot._outnumberedLeaveAt = nil
	end
	local attacking = activeMode == BOT_MODE_ATTACK
		or activeMode == BOT_MODE_TEAM_ROAM
		or activeMode == BOT_MODE_ROAM
		or Fu.IsGoingOnSomeone(bot)
	-- Game 103 fix (#330 item 5): an attacking bot that sees enemy heroes >= allies + 2 within 1600 (1200 until game
	-- 104) leaves before the first hit (RetreatRules.PreHitLeave). Game 104 fix (#330 item 30): hit or not, it also
	-- leaves when the enemy heroes within 1400 (the radius ours are counted in, so an ally at 1500 does not make an even
	-- fight look outnumbered) outnumber us by one and their estimated damage kills it in under 4s
	-- (RetreatRules.FastDeathLeave). Then the healthy rule below asks OutnumberedLeave (a kill in reach stays). The damage
	-- estimate runs only when the counts already say outnumbered.
	local preHit, fastDeath = false, false
	local farVisible, fastToDie = -1, nil
	if not outnumbered and not freeKill and attacking and not stronger and hpRatio >= RetreatRules.PRE_HIT_HP then
		farVisible = Fu.GetEnemyCount(bot, RetreatRules.PRE_HIT_RADIUS)
		preHit = RetreatRules.PreHitLeave(hpRatio, hit, farVisible, alliesNearby, stronger)
		if not preHit and RetreatRules.FastDeathCounts(hpRatio, enemiesNearby, alliesNearby, stronger) then
			local fastIncoming = 0
			for _, enemyHero in pairs(bot:GetNearbyHeroes(1400, true, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
					fastIncoming = fastIncoming
						+ (enemyHero:GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_ALL) or 0)
				end
			end
			fastToDie = (botHealth or bot:GetHealth()) / math.max(1, fastIncoming / 3)
			fastDeath = RetreatRules.FastDeathLeave(hpRatio, fastToDie, enemiesNearby, alliesNearby, stronger)
		end
		outnumbered = preHit or fastDeath
	end
	local holding = bot._hardRetreatUntil ~= nil and now < bot._hardRetreatUntil and activeMode == BOT_MODE_RETREAT
	pcall(TimeToDieShadow, attacking, outnumbered, alliesNearby, enemiesNearby)
	if freeKill or not outnumbered or not attacking and not holding then
		-- Game 038: the old rule (Meepo clones not counted, stale sightings at any HP) fired 156 times on healthy
		-- bots. Say when it would have, to show the new rule holding the fight. At most every 5s.
		local oldAllies = Fu.GetAllyCount(bot, 1400)
		local oldOutnumbered = oldAllies <= 1 and pressure >= 2 or pressure >= oldAllies + 1 and not stronger
		if
			not outnumbered
			and oldOutnumbered
			and attacking
			and not freeKill
			and hpRatio >= 0.6
			and now >= (bot._hardRetreatSkipLogAt or -999)
		then
			bot._hardRetreatSkipLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s healthy-fight-kept hp=%.2f allies=%d visible=%d recent=%d hit=%s",
					now,
					HeroName(),
					hpRatio,
					alliesNearby,
					enemiesNearby,
					#lastSeen,
					tostring(hit)
				)
			)
		end
		bot._hardRetreatUntil = nil
		return 0, 201
	end
	if hpRatio < 0.6 or holding and hpRatio < 0.7 then
		-- #330 (maintainer, 2026-12-27: "1 vs 3 low HP enemies should be triple kill"): the head count gives way to a
		-- clear take on the bot's hero target in reach when the others weigh less than our heroes near
		-- (RetreatRules.ClearTakeStays; live game bebd18b t=1768, Terrorblade at 55% on Dazzle at 45%). toKill: the
		-- target's HP over the damage of the bot and its allies near; toDie: the bot's HP over the damage of every enemy
		-- hero in sight within 1400 (3 s estimates, as the healthy leave below). The others: FogFight.OthersNear, the
		-- pressure heroes but the target by HP share. [SHy-RETREAT] t= <hero> hard-retreat-clear stay= why= hp= allies=
		-- pressure= target= targetHp= toKill= toDie= others= othersW= hps= holding= mode=, every 3 s per bot once a
		-- target is in reach.
		local clearToKill, clearToDie = nil, nil
		if
			Fu.IsValidHero(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and GetUnitToUnitDistance(bot, botTarget) <= (bot:GetAttackRange() or 150) + 400
		then
			local teamDamage, incoming = 0, 0
			for _, ally in pairs(bot:GetNearbyHeroes(1400, false, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(ally) and not ally:IsIllusion() then
					teamDamage = teamDamage
						+ (ally:GetEstimatedDamageToTarget(true, botTarget, 3.0, DAMAGE_TYPE_ALL) or 0)
				end
			end
			for _, enemyHero in pairs(bot:GetNearbyHeroes(1400, true, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
					incoming = incoming + (enemyHero:GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_ALL) or 0)
				end
			end
			clearToKill = botTarget:GetHealth() / math.max(1, teamDamage / 3)
			clearToDie = (botHealth or bot:GetHealth()) / math.max(1, incoming / 3)
		end
		local othersWeight, othersCount, othersHps = nil, 0, "-"
		if clearToKill ~= nil and RetreatRules.ClearTake(clearToKill, clearToDie) then
			local okFog, FogFight = pcall(require, GetScriptDirectory() .. "/lib/systems/fog_fight")
			if okFog and FogFight ~= nil and FogFight.OthersNear ~= nil then
				local okWeight, weight, count, hps =
					pcall(FogFight.OthersNear, bot:GetLocation(), 2000, 5.0, botTarget:GetUnitName())
				if okWeight then
					othersWeight, othersCount, othersHps = weight, count, hps
				end
			end
		end
		local clearStay, clearWhy = RetreatRules.ClearTakeStays(clearToKill, clearToDie, othersWeight, alliesNearby)
		if clearToKill ~= nil and now >= (bot._hardRetreatClearLogAt or -999) then
			bot._hardRetreatClearLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s hard-retreat-clear stay=%s why=%s hp=%.2f allies=%d pressure=%d target=%s targetHp=%.2f toKill=%.1f toDie=%.1f others=%d othersW=%.2f hps=%s holding=%s mode=%d",
					now,
					HeroName(),
					tostring(clearStay),
					clearWhy,
					hpRatio,
					alliesNearby,
					pressure,
					(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
					botTarget:GetHealth() / math.max(1, botTarget:GetMaxHealth()),
					clearToKill,
					clearToDie,
					othersCount,
					othersWeight or -1,
					othersHps,
					tostring(holding),
					activeMode or -1
				)
			)
		end
		if clearStay then
			bot._hardRetreatUntil = nil
			return 0, 201
		end
		bot._hardRetreatUntil = now + 3
		if now >= (bot._hardRetreatLogAt or -999) then
			bot._hardRetreatLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s hard-retreat %s hp=%.2f allies=%d pressure=%d mode=%d",
					now,
					HeroName(),
					holding and "hold" or "over-attack",
					hpRatio,
					alliesNearby,
					pressure,
					activeMode or -1
				)
			)
		end
		return 0.98, holding and 202 or 201
	end
	-- Healthy but clearly outnumbered (seen, two more than us, being hit): back off. Held for 2s like the
	-- hurt case; without the hold it returned 0 on the next think (retreat active, no longer attacking) and
	-- attack won back, a one-think pulse every time.
	-- Game 099, 34:01 (#159 item 5): at 0.7 it lost to Valve's attack mode (0.95), and Templar Assassin stayed in a
	-- 2 v 5 at full HP and died 7s later. Now it leaves at 0.98 unless a kill is in reach
	-- (RetreatRules.OutnumberedLeave): the bot's hero target, within its attack range + 400, dies to the bot and its allies near (their estimated
	-- damage over 3s, the engine's estimate the duel and finish rules use) within 2.5s and before the visible enemy
	-- heroes near kill the bot.
	bot._hardRetreatUntil = now + 2
	local toKill, toDie = nil, nil
	local target = botTarget
	if
		Fu.IsValidHero(target)
		and not Fu.IsSuspiciousIllusion(target)
		and GetUnitToUnitDistance(bot, target) <= (bot:GetAttackRange() or 150) + 400
	then
		local teamDamage = 0
		for _, ally in pairs(bot:GetNearbyHeroes(1400, false, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(ally) and not ally:IsIllusion() then
				teamDamage = teamDamage + (ally:GetEstimatedDamageToTarget(true, target, 3.0, DAMAGE_TYPE_ALL) or 0)
			end
		end
		toKill = target:GetHealth() / math.max(1, teamDamage / 3)
	end
	-- The fast-death read already has the estimate. A pre-hit leave reads it within PRE_HIT_RADIUS, where it counted the
	-- enemy heroes; the others within 1400.
	toDie = fastToDie
	if toDie == nil then
		local incoming = 0
		for _, enemyHero in
			pairs(bot:GetNearbyHeroes(preHit and RetreatRules.PRE_HIT_RADIUS or 1400, true, BOT_MODE_NONE) or {})
		do
			if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				incoming = incoming + (enemyHero:GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_ALL) or 0)
			end
		end
		toDie = (botHealth or bot:GetHealth()) / math.max(1, incoming / 3)
	end
	-- Game 216 fix (RetreatRules.OutnumberedLeave deep-base / deep-slow): where the bot stands against their Ancient.
	local deep = nil
	local okDeep, ourAncient, theirAncient = pcall(function()
		return GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
	end)
	if okDeep and ourAncient ~= nil and theirAncient ~= nil then
		local toTheirs = GetUnitToUnitDistance(bot, theirAncient)
		deep = {
			enemyHalf = toTheirs < GetUnitToUnitDistance(bot, ourAncient),
			inBase = toTheirs <= RetreatRules.DEEP_BASE_RADIUS,
			visible = math.max(enemiesNearby, farVisible),
			allies = alliesNearby,
			targetHp = toKill ~= nil and Fu.GetHP(target) or nil,
		}
	end
	local leave, leaveWhy = RetreatRules.OutnumberedLeave(toKill, toDie, deep)
	-- #330 item 93 (2026-12-28 decision): a sure kill inside their base stays; logged here, ahead of the pre-hit /
	-- fast-death return, and settled 6 s later in GetDesire (Retreat.DeepStayOpen / DeepStaySettle).
	if leaveWhy == "sure-kill" then
		Retreat.DeepStayOpen(now, target, toKill, toDie, alliesNearby, deep.visible, hpRatio)
	end
	-- The leave rule's own reason, kept when fast-death / pre-hit names the line (live game 236: why=fast-death hid
	-- which rule sent Bloodseeker away from a 1.5 s kill).
	local leaveRule = leaveWhy
	-- #503: the Aegis carrier counts its second life (RetreatRules.AegisFight: toDie x 2 + 5) before it leaves; it
	-- stays when the kill fits that time and it is not alone against 3+ (the enemy heroes the leave counted). No hero
	-- target in reach (toKill nil) still leaves. [SHy-RETREAT] aegis-fight why=fast-death|pre-hit|dies-first|slow-kill.
	if leave and Fu.IsHaveAegis(bot) then
		local aegisEnemies = math.max(enemiesNearby, farVisible)
		local aegisStay, _, toDieAegis = RetreatRules.AegisFight(toKill, toDie, alliesNearby, aegisEnemies)
		if aegisStay then
			RetreatRules.LogAegisFight(
				bot,
				now,
				HeroName(),
				fastDeath and "fast-death" or preHit and "pre-hit" or leaveWhy,
				toKill,
				toDie,
				toDieAegis,
				alliesNearby,
				aegisEnemies,
				hpRatio
			)
			-- No hold either: the 2s hold above would turn into the hurt retreat under 70% HP on the next think.
			bot._hardRetreatUntil = nil
			leave, leaveWhy = false, "aegis-fight"
		end
	end
	if preHit or fastDeath then
		if not leave then
			-- A kill in reach: the pre-hit and fast-death rules do not take the fight away (and set no hold).
			bot._hardRetreatUntil = nil
			return 0, 201
		end
		leaveWhy = fastDeath and "fast-death" or "pre-hit"
	end
	-- Every 3s, or when the verdict changes (at most once a second).
	if
		now >= (bot._hardRetreatLogAt or -999)
		or leaveWhy ~= bot._outnumberedWhy and now >= (bot._outnumberedWhyLogAt or -999)
	then
		bot._hardRetreatLogAt = now + 3
		bot._outnumberedWhyLogAt = now + 1
		bot._outnumberedWhy = leaveWhy
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s hard-retreat healthy-outnumbered hp=%.2f allies=%d visible=%d hit=%s leave=%s why=%s rule=%s toKill=%.1f toDie=%.1f target=%s mode=%d far=%d",
				now,
				HeroName(),
				hpRatio,
				alliesNearby,
				enemiesNearby,
				tostring(hit),
				tostring(leave),
				leaveWhy,
				leaveRule,
				toKill or -1,
				toDie,
				Fu.IsValidHero(target) and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "none",
				activeMode or -1,
				farVisible
			)
		)
	end
	if leave then
		bot._outnumberedLeaveUntil = now + RetreatRules.LEAVE_HOLD
		bot._outnumberedLeaveAt = now
		return RetreatRules.OUTNUMBERED_LEAVE_DESIRE, 201
	end
	return BOT_MODE_DESIRE_ABSOLUTE, 201
end
-- Low HP in a creep wave or under a tower, at any game time (RetreatRules.CreepLowRetreat). Game 062, 17:34: Weaver
-- died to creeps in attack mode (0.71-0.74), 13% -> 3% in 3.5s, no enemy hero near. 0.98 like the hard retreat:
-- attack reads up to 0.95, and BOT_MODE_DESIRE_VERYHIGH is only 0.6. Held 3s whichever mode is active (mode_hold does
-- not hold desires above 0.9), renewed while creeps or a tower are in reach and through a TP home (game 064, 42:04:
-- Death Prophet's TP was lost to push mode, see RetreatRules.CreepLowRetreat).
-- byRoshan: called from the Roshan / Tormentor exemption below, where Roshan's hits count as creep hits. Game 063,
-- 21:15 Earth Spirit and 46:03 Alchemist died to Roshan in Roshan mode: the exemption returned NONE above 20% HP, so
-- this rule fired only at 15% / 11%, and Roshan mode called Alchemist back in between (t=2755 out at 18%, t=2758
-- called, died t=2764). A Roshan exit holds while HP is under 35% and the bot is within 2500 of the pit (the radius
-- of the pit-leave rule, tag 217), not only while a creep is within 700.
local CREEP_LOW_PIT_HOLD = 2500
local function CreepLowDesire(byRoshan)
	local now = DotaTime()
	if
		bot:HasModifier("modifier_fountain_aura_buff")
		-- Medusa's Mana Shield takes the hits while she has mana (the generic formula below reads her by mana too).
		or botName == "npc_dota_hero_medusa" and mpRatio >= 0.3
	then
		bot._creepLowUntil = nil
		bot._creepLowByRoshan = nil
		return 0
	end
	local creepHit = bot:WasRecentlyDamagedByCreep(2.0)
	local towerHit = bot:WasRecentlyDamagedByTower(2.0)
	local holding = bot._creepLowUntil ~= nil and now < bot._creepLowUntil
	if not creepHit and not towerHit and not holding then
		bot._creepLowUntil = nil
		bot._creepLowByRoshan = nil
		bot._creepLowReleaseHp = nil
		bot._creepLowTpDropped = nil
		return 0
	end
	-- Game 103 fix (#330): the Aegis carrier is not walked out of the fight by creeps or a tower (RetreatRules.AegisStay;
	-- not at Roshan, where byRoshan counts Roshan's hits).
	if not byRoshan and RetreatRules.AegisStay(Fu.IsHaveAegis(bot), Fu.GetHP(bot)) then
		bot._creepLowUntil = nil
		bot._creepLowByRoshan = nil
		bot._creepLowReleaseHp = nil
		if now >= (bot._creepAegisStayLogAt or -999) then
			bot._creepAegisStayLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s aegis-stay why=creep-low hp=%.2f creepHit=%s towerHit=%s mode=%d",
					now,
					HeroName(),
					Fu.GetHP(bot),
					tostring(creepHit),
					tostring(towerHit),
					activeMode or -1
				)
			)
		end
		return 0
	end
	local channeling = bot:IsChanneling()
	local teleporting = channeling and bot:HasModifier("modifier_teleporting")
	local creepCount = #(bot:GetNearbyCreeps(700, true) or {})
	local towerNear = #(bot:GetNearbyTowers(900, true) or {}) > 0
	local roshanPit = (byRoshan or bot._creepLowByRoshan) and Fu.GetCurrentRoshanLocation() or nil
	local nearPit = roshanPit ~= nil and GetUnitToLocationDistance(bot, roshanPit) < CREEP_LOW_PIT_HOLD
	local canFinish = not channeling and FinishKillExempt("creep-low")
	-- Seconds to die at the HP loss rate of the last ~2s (sampled in GetDesire, #294). Not at Roshan: there the 25%
	-- line and the pit hold stay as they were (a Roshan tank loses HP fast on purpose).
	local roshanSide = byRoshan or bot._creepLowByRoshan or activeMode == BOT_MODE_ROSHAN
	local secondsToDie = not roshanSide and RetreatRules.SecondsToDie(bot._creepLowHpSamples, now, bot:GetHealth())
		or nil
	-- The TP's time left (#12): modifier_teleporting counts down with the clock (docs/BOT_API_RUNTIME.md); the
	-- first think that saw the channel is the fallback.
	local tpLeft = nil
	if teleporting then
		bot._creepLowTpSeenAt = bot._creepLowTpSeenAt or now
		local okLeft, left = pcall(function()
			return bot:GetModifierRemainingDuration(bot:GetModifierByName("modifier_teleporting"))
		end)
		tpLeft = okLeft and type(left) == "number" and left > 0 and left
			or math.max(0, RetreatRules.TP_CHANNEL - (now - bot._creepLowTpSeenAt))
	else
		bot._creepLowTpSeenAt = nil
	end
	-- The steady chip start (game 100): lane creeps only (not a jungle camp, not Roshan).
	local chipOn = not roshanSide and creepHit and #(bot:GetNearbyLaneCreeps(700, true) or {}) > 0
	local fire, renew, why = RetreatRules.CreepLowRetreat(
		hpRatio,
		creepHit,
		towerHit,
		canFinish,
		channeling,
		holding,
		creepCount > 0 or towerNear or nearPit,
		teleporting,
		{
			secondsToDie = secondsToDie,
			heroHit = bot:WasRecentlyDamagedByAnyHero(2.0),
			releaseHp = bot._creepLowReleaseHp,
			towerNear = towerNear,
			tpLeft = tpLeft,
			tpDropWhy = teleporting and bot._creepLowTpDropped ~= nil and bot._creepLowTpDropped.why or nil,
			chipSeconds = chipOn and bot._creepChipSeconds or nil,
			chipLost = chipOn and bot._creepChipLost or nil,
		}
	)
	if not fire then
		if canFinish and hpRatio < RetreatRules.CREEP_LOW_HP and now >= (bot._creepLowSkipLogAt or -999) then
			bot._creepLowSkipLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s creep-low-skip why=finish hp=%.2f creeps=%d mode=%d",
					now,
					HeroName(),
					hpRatio,
					creepCount,
					activeMode or -1
				)
			)
		end
		-- A channel that is not a TP (or a TP that modifier_teleporting did not show) ended a live hold: say so,
		-- so a game without tp-keep lines tells "no TP" from "TP not detected".
		if channeling and holding then
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s creep-low drop why=channel tp=%s hp=%.2f mode=%d",
					now,
					HeroName(),
					tostring(teleporting),
					hpRatio,
					activeMode or -1
				)
			)
		end
		bot._creepLowUntil = nil
		bot._creepLowByRoshan = nil
		bot._creepLowTpLogged = nil
		bot._creepLowReleaseHp = nil
		bot._creepLowTpDropped = nil
		return 0
	end
	if renew then
		bot._creepLowUntil = now + 3
	end
	if byRoshan then
		bot._creepLowByRoshan = true
	end
	-- Started on the HP loss rate above the 25% line: keep the hold until a little above that HP (or the window runs
	-- out), not the usual 35%, which it is already over.
	if (why == "fast" or why == "chip") and not holding then
		bot._creepLowReleaseHp = RetreatRules.CreepLowReleaseHp(hpRatio)
	elseif not holding and why == "low" then
		bot._creepLowReleaseHp = nil
	end
	-- #12, game 099 23:16: a TP that a tower or the creeps end before it lands is dropped; the bot walks out
	-- (retreat stays at 0.98, Valve's retreat walks it home). A move order is what breaks the channel (the retreat
	-- Think is Valve's and leaves a TP alone), and the TP rule is kept off while the danger lasts
	-- (bot._noTpUntil, read by the TP wrapper in ability_item_usage_generic.lua), so it is not cast again in place.
	local tpBreak = why ~= nil and string.sub(why, 1, 8) == "tp-drop-" and string.sub(why, 9) or nil
	if not channeling then
		tpBreak = RetreatRules.TpBreak(towerHit or towerNear, secondsToDie, nil)
	end
	if tpBreak ~= nil then
		bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 0.5)
	end
	if teleporting then
		if tpBreak ~= nil then
			-- Sent again every 0.3s while the channel goes on (an order from the desire check breaking it is
			-- unverified: game 100, death_prophet t=2558 sent one and was still channeling a second later); orders= in
			-- the log says how many it took. The drop is kept for the whole channel (tpDropWhy above). From the third
			-- order on a stop order goes first (clears=), in case a move alone does not break a channel; the
			-- tp-drop-result line (GetDesire) says whether and when the channel ended.
			local drop = bot._creepLowTpDropped
			if drop == nil then
				drop = { at = -999, orders = 0, clears = 0, firstAt = now, from = bot:GetLocation(), why = tpBreak }
				bot._creepLowTpDropped = drop
			end
			if now - drop.at >= 0.3 then
				drop.at = now
				drop.orders = drop.orders + 1
				if drop.orders >= 3 then
					drop.clears = drop.clears + 1
					bot:Action_ClearActions(true)
				end
				bot:Action_MoveToLocation(Fu.GetTeamFountain())
				if drop.loggedAt == nil or now - drop.loggedAt >= 1 then
					drop.loggedAt = now
					pcall(
						print,
						string.format(
							"[SHy-RETREAT] t=%.0f %s creep-low tp-drop why=%s hp=%.2f ttd=%.1f tpLeft=%.1f creeps=%d tower=%s mode=%d orders=%d",
							now,
							HeroName(),
							tpBreak,
							hpRatio,
							secondsToDie or -1,
							tpLeft or -1,
							creepCount,
							tostring(towerHit or towerNear),
							activeMode or -1,
							drop.orders
						)
					)
				end
			end
			return 0.98
		end
		-- Once per TP channel: the line that shows retreat kept the TP (did the bot arrive? the next creep-low line,
		-- or none because the fountain ended the rule).
		if not bot._creepLowTpLogged then
			bot._creepLowTpLogged = true
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s creep-low tp-keep hp=%.2f ttd=%.1f tpLeft=%.1f creeps=%d tower=%s mode=%d",
					now,
					HeroName(),
					hpRatio,
					secondsToDie or -1,
					tpLeft or -1,
					creepCount,
					tostring(towerHit or towerNear),
					activeMode or -1
				)
			)
		end
		return 0.98
	end
	bot._creepLowTpLogged = nil
	bot._creepLowTpDropped = nil
	if tpBreak ~= nil and now >= (bot._creepLowTpBlockLogAt or -999) then
		bot._creepLowTpBlockLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s creep-low tp-block why=%s hp=%.2f ttd=%.1f creeps=%d mode=%d",
				now,
				HeroName(),
				tpBreak,
				hpRatio,
				secondsToDie or -1,
				creepCount,
				activeMode or -1
			)
		)
	end
	if now >= (bot._creepLowLogAt or -999) or (why == "fast" or why == "chip") and not holding then
		bot._creepLowLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s creep-low %s why=%s hp=%.2f ttd=%.1f release=%.2f chipSecs=%.1f chipLost=%.2f creeps=%d tower=%s mode=%d src=%s renew=%s",
				now,
				HeroName(),
				holding and "hold" or "start",
				tostring(why),
				hpRatio,
				secondsToDie or -1,
				math.max(RetreatRules.CREEP_LOW_RELEASE_HP, bot._creepLowReleaseHp or 0),
				bot._creepChipSeconds or 0,
				bot._creepChipLost or 0,
				creepCount,
				tostring(towerHit or towerNear),
				activeMode or -1,
				bot._creepLowByRoshan and "roshan" or "wave",
				tostring(renew)
			)
		)
	end
	return 0.98
end
-- The Ancient stay's hurt latch (#140, RetreatRules.AncientStay): bot._ancientStayHurt is set in GetDesireHelper when a
-- hurt bot is let out of the stay, and ends here when it is healed (LastStandRules.Hurt says fit again) or dead.
-- Per think while it is set: one HP read and one fountain-buff read; nothing while it is not.
-- Lines (once per latch that the old rule would have held, a new start at most every 5 s):
--   [SHy-RETREAT] ancient-stay-hurt was=<243|246: the tag it gave before #140> hp= desire= line= (retreat's answer
--     on that think) allies= enemies= (alive) ancDist= fountainDist= units= (the enemy score near the Ancient) mode=
--   [SHy-RETREAT] ancient-stay-healed / ancient-stay-died hp= secs= fountain=<1: it stood in the fountain on the way>
--     maxDesire= (retreat's highest answer meanwhile)
-- Deaths so far (GetHeroDeaths), or nil: a death the dead-think check missed still ends the latch as died.
function Retreat.HeroDeaths()
	local ok, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	return ok and deaths or nil
end
function Retreat.AncientStayEnd(now, died)
	local stay = bot._ancientStayHurt
	bot._ancientStayHurt = nil
	if stay == nil or not stay.logged then
		return
	end
	if not died and stay.deaths ~= nil then
		local deathsNow = Retreat.HeroDeaths()
		died = deathsNow ~= nil and deathsNow > stay.deaths
	end
	pcall(
		print,
		string.format(
			"[SHy-RETREAT] t=%.0f %s %s hp=%.2f secs=%.0f fountain=%d maxDesire=%.2f",
			now,
			HeroName(),
			died and "ancient-stay-died" or "ancient-stay-healed",
			died and 0 or Fu.GetHP(bot),
			now - stay.at,
			stay.fountain and 1 or 0,
			stay.maxDesire or 0
		)
	)
end
function Retreat.AncientStayAfter(now, desire)
	local stay = bot._ancientStayHurt
	if stay == nil then
		return
	end
	local hp = Fu.GetHP(bot)
	if not Retreat.LastStandRules.Hurt(true, hp) then
		Retreat.AncientStayEnd(now, false)
		return
	end
	stay.maxDesire = math.max(stay.maxDesire or 0, desire)
	if not stay.fountain and bot:HasModifier("modifier_fountain_aura_buff") then
		stay.fountain = true
	end
	if stay.pending then
		stay.pending = nil
		stay.logged = true
		bot._ancientStayLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s ancient-stay-hurt was=%d hp=%.2f desire=%.2f line=%d allies=%d enemies=%d ancDist=%d fountainDist=%d units=%.1f mode=%d",
				now,
				HeroName(),
				stay.was or 0,
				stay.hp or hp,
				desire,
				retreatLine,
				stay.allies or 0,
				stay.enemies or 0,
				math.floor(stay.ancientDist or 0),
				math.floor(bot:DistanceFromFountain()),
				stay.units or 0,
				activeMode or -1
			)
		)
	end
end
function GetDesire()
	-- Death and respawn times, for the evasive logger; the retreat holds end with the death.
	Retreat.Step("retreat.entry")
	local now = DotaTime()
	if not bot:IsAlive() then
		if bot._ancientStayHurt ~= nil then
			Retreat.AncientStayEnd(now, true)
		end
		bot._retreatDeadAt = now
		bot._towerEscapeUntil = nil
		bot._hardRetreatUntil = nil
		bot._overEvasiveUntil = nil
		bot._creepLowUntil = nil
		bot._outnumberedLeaveUntil = nil
		bot._creepLowTpDropped = nil
	end
	-- #330 item 93: the deep-base sure-kill stay's result (kill / died / neither), 6 s after the stay.
	if bot._deepBaseStay ~= nil then
		Retreat.DeepStaySettle(now)
	end
	-- Game 105 fix (#330): the last time a retreat or a leave was live, for Huskar's full-HP read
	-- (RetreatRules.HuskarHpRewrite). The hold fields are cleared when their hold ends, so the time is kept here, on
	-- every think (the Huskar rule sits behind early returns). Live: the duel leave lift, the outnumbered-leave,
	-- hard-retreat and creep-low holds, and the retreat hold's first 2s (DuelRules.HOLD_SECONDS). Hold events only,
	-- not "retreat is the active mode": a blocked read keeps retreat up, which must not block the read again.
	if
		(bot._duelLeaveUntil or -999) > now
		or (bot._outnumberedLeaveUntil or -999) > now
		or (bot._hardRetreatUntil or -999) > now
		or (bot._creepLowUntil or -999) > now
		or bot._retreatHeldDesire ~= nil
			and bot._retreatHeldDesire.startedAt ~= nil
			and now - bot._retreatHeldDesire.startedAt <= 2
	then
		bot._bbRewriteHoldAt = now
	end
	if now - (bot._retreatDesireAt or -999) > 1.5 then
		bot._retreatResumeAt = now
	end
	-- A tower hold ends with the death too (tower-hold-clear why=death; game 068, t=812-848, Puck). The hold check
	-- also compares the death count, for a death this think never saw.
	if not bot:IsAlive() and bot._towerChaseHold ~= nil then
		Retreat.TowerChaseHoldRun()
	end
	-- Closes a dive that is over ([SHy-DIVE] tower-dive-end); free without one.
	Retreat.TowerDive.Settle(bot)
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	bot._retreatDesireAt = now
	-- The HP loss rate for the creep-low rule (#294, RetreatRules.SecondsToDie): sampled here, ahead of every early
	-- return of the rules, so the rate is fresh when the rule runs.
	bot._creepLowHpSamples = RetreatRules.HpSample(bot._creepLowHpSamples, now, bot:GetHealth())
	-- The steady creep chip window (game 100, RetreatRules.CreepLossTrack), kept here for the same reason.
	bot._creepChip, bot._creepChipSeconds, bot._creepChipLost = RetreatRules.CreepLossTrack(
		bot._creepChip,
		now,
		bot:WasRecentlyDamagedByCreep(1.5) or bot:WasRecentlyDamagedByTower(1.5),
		bot:WasRecentlyDamagedByAnyHero(2.0),
		bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	)
	-- Did a TP drop (creep-low tp-drop, below) end the channel? Checked here, ahead of the fountain return in
	-- CreepLowDesire, so a TP that landed anyway is logged too: once when the channel ends (channelEnded=true; a
	-- fountainDist under ~1500 means it landed, not that it broke), and once if it still runs 1s after the first
	-- order (channelEnded=false). orders= move orders sent, clears= stop orders sent with them (from the third on).
	do
		local tpDrop = bot._creepLowTpDropped
		if tpDrop ~= nil and tpDrop.firstAt ~= nil and bot:IsAlive() then
			local stillTp = bot:IsChanneling() and bot:HasModifier("modifier_teleporting")
			if not stillTp or not tpDrop.lateLogged and now - tpDrop.firstAt >= 1 then
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s creep-low tp-drop-result channelEnded=%s after=%.1f orders=%d clears=%d moved=%.0f fountainDist=%.0f hp=%.2f why=%s",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(not stillTp),
						now - tpDrop.firstAt,
						tpDrop.orders or 0,
						tpDrop.clears or 0,
						tpDrop.from ~= nil and GetUnitToLocationDistance(bot, tpDrop.from) or -1,
						bot:DistanceFromFountain(),
						bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
						tostring(tpDrop.why)
					)
				)
				if stillTp then
					tpDrop.lateLogged = true
				else
					bot._creepLowTpDropped = nil
				end
			end
		end
	end
	-- Bramble Maze probe (#310): logs what the bot API shows of an enemy Bramble Maze; nothing reads it yet.
	pcall(require(GetScriptDirectory() .. "/lib/systems/bramble_probe").Tick, bot)
	retreatLine = 0
	local desire = GetDesireHelper()
	-- Read by hero scripts that must not start a long cast while the bot wants to run (hero_alchemist.lua: no brew;
	-- the active mode alone misses it, game 063 t=2060: retreat 1.10 line 383 while another mode was active).
	-- bot._retreatDesireAt (set above) says how fresh they are.
	Retreat.Step("retreat.after")
	bot._retreatDesireNow, bot._retreatLineNow = type(desire) == "number" and desire or 0, retreatLine
	-- #140: the Ancient stay's hurt latch, with this think's retreat answer (nothing while no latch is set).
	if bot._ancientStayHurt ~= nil then
		Retreat.AncientStayAfter(now, bot._retreatDesireNow)
	end
	-- Rooted: retreat can only order a move, and a rooted hero can't move. Game 040, 5:40: Outworld Destroyer,
	-- rooted by Earthbind at 26% HP, stood still in retreat mode while Meepo hit him. With an enemy hero in reach,
	-- step aside (low desire) so attack mode fights back; spells and items run in their own think anyway. Retreat
	-- comes back as soon as the root ends.
	if
		type(desire) == "number"
		and desire > BOT_MODE_DESIRE_LOW
		and bot:IsAlive()
		and bot:IsRooted()
		and not bot:IsStunned()
		and not bot:IsHexed()
		and not bot:IsDisarmed()
	then
		local reach = bot:GetAttackRange() + 200
		local fightBackTarget = nil
		for _, enemyHero in pairs(bot:GetNearbyHeroes(math.min(1600, reach), true, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(enemyHero) and Fu.CanBeAttacked(enemyHero) then
				if fightBackTarget == nil or enemyHero:GetHealth() < fightBackTarget:GetHealth() then
					fightBackTarget = enemyHero
				end
			end
		end
		if fightBackTarget ~= nil then
			if now >= (bot._rootedLogAt or -999) then
				bot._rootedLogAt = now + 3
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s rooted act=fight-back target=%s hp=%.2f desire=%.2f",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						(string.gsub(fightBackTarget:GetUnitName(), "npc_dota_hero_", "")),
						bot:GetHealth() / bot:GetMaxHealth(),
						desire
					)
				)
			end
			return BOT_MODE_DESIRE_LOW
		end
	end
	-- A healthy bot wanting to retreat: say which rule (game 014, 35:30: Medusa at full HP and
	-- mana backed off from a 1v1 with OD, and nothing in the log said why). At most every 5s.
	if type(desire) == "number" and desire >= 0.5 and bot:IsAlive() and bot:GetHealth() >= 0.8 * bot:GetMaxHealth() then
		if DotaTime() >= (bot._retreatLogAt or -999) then
			bot._retreatLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s desire=%.2f line=%d hp=%.2f mp=%.2f enemies1200=%d allies1200=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					desire,
					retreatLine,
					bot:GetHealth() / bot:GetMaxHealth(),
					bot:GetMana() / math.max(1, bot:GetMaxMana()),
					#(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}),
					#(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {})
				)
			)
		end
	end
	-- The creep-low window is live but another rule returned first with less than its 0.98 (game 064, 42:08: push
	-- 0.90 won right after a creep-low hold line and the log could not say which rule let it). At most every 3s.
	if
		type(desire) == "number"
		and desire < 0.98
		and bot._creepLowUntil ~= nil
		and now < bot._creepLowUntil
		and now >= (bot._creepLowUnderLogAt or -999)
	then
		bot._creepLowUnderLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s creep-low-undercut desire=%.2f line=%d hp=%.2f mode=%d channel=%s",
				now,
				HeroName(),
				desire,
				retreatLine,
				hpRatio or -1,
				activeMode or -1,
				tostring(bot:IsChanneling())
			)
		)
	end
	return desire
end
-- #375 (game 120 review; games 256 and 257): retreat lets go under Shallow Grave / False Promise only for a hero that
-- fights on under it (RetreatRules.SaveBuffRetreatOff). One that leaves under it (cast it on itself, or was
-- retreating when it landed: the TP home's rule, Usage.GraveLeaving) keeps retreat, so Valve's evasive mode no longer
-- holds it in place until the buff ends. Two modifier reads per think, as before; the rest only under the buff.
-- [SHy-RETREAT] t= <hero> grave-retreat keep=on|off why=leave|fight|tp was= left= self= leaving= hp=
-- (when why changes).
function Retreat.SaveBuffOff()
	local left = math.max(
		Fu.GetModifierTime(bot, "modifier_dazzle_shallow_grave"),
		Fu.GetModifierTime(bot, "modifier_oracle_false_promise_timer")
	)
	if left <= RetreatRules.SAVE_BUFF_OFF then
		bot._saveBuffRetreatWhy = nil
		return false
	end
	local now = DotaTime()
	local tping = bot:HasModifier("modifier_teleporting") or now < (bot._graveTpUntil or -999)
	local selfCast = (bot._graveUntil or -999) > now
	-- Notes the landing on the landing think itself (the note at the end of this desire comes too late for it).
	local leaving = Fu.SaveLandingLeaving(bot)
	local off, why = RetreatRules.SaveBuffRetreatOff(left, tping, selfCast, leaving)
	if why ~= bot._saveBuffRetreatWhy then
		-- was= the previous why under this buff (nil: its first line). `leaving=true was=fight` is the landing-think
		-- gap of games 319/320 (#375): the landing read as fight, then as leave.
		local was = bot._saveBuffRetreatWhy
		bot._saveBuffRetreatWhy = why
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s grave-retreat keep=%s why=%s was=%s left=%.1f self=%s leaving=%s hp=%.2f",
				now,
				HeroName(),
				off and "off" or "on",
				tostring(why),
				tostring(was),
				left,
				tostring(selfCast),
				tostring(leaving),
				Fu.GetHP(bot)
			)
		)
	end
	return off
end
function GetDesireHelper()
	Retreat.Step("retreat.evasive")
	activeMode = bot:GetActiveMode()
	-- The last time the bot was in a defend-tower mode, for the high-ground bonus skip (RetreatRules.SkipHighGroundBonus).
	if
		activeMode == BOT_MODE_DEFEND_TOWER_TOP
		or activeMode == BOT_MODE_DEFEND_TOWER_MID
		or activeMode == BOT_MODE_DEFEND_TOWER_BOT
	then
		bot._retreatDefendAt = DotaTime()
	end
	if activeMode == BOT_MODE_EVASIVE_MANEUVERS and bot:IsAlive() then
		pcall(LogEvasiveEntry)
	end
	if
		not bot:IsAlive()
		or bot:HasModifier("modifier_dazzle_nothl_projection_soul_clone")
		or bot:HasModifier("modifier_skeleton_king_reincarnation_scepter_active")
		or bot:HasModifier("modifier_item_helm_of_the_undying_active")
		or bot:GetUnitName() == "npc_dota_hero_lone_druid" and bot:HasModifier("modifier_fountain_aura_buff") and DotaTime() < 0
		or bot:HasModifier("modifier_item_satanic_unholy")
		or Fu.GetModifierTime(bot, "modifier_abaddon_borrowed_time") > 2
		or Fu.GetModifierTime(bot, "modifier_muerta_pierce_the_veil_buff") > 2
		-- #375: not while the bot TPs home under the buff (ability_item_usage_generic.lua Usage.GraveTp): retreat stays
		-- up through the channel, so Valve's evasive mode does not take the bot and break the TP. Nor for a hero that
		-- leaves under it (Retreat.SaveBuffOff, above).
		or Retreat.SaveBuffOff()
		or JinguFightOn()
	then
		bot._towerEscapeUntil = nil
		bot._hardRetreatUntil = nil
		bot._overEvasiveUntil = nil
		bot._creepLowUntil = nil
		return RetreatTag(142, BOT_MODE_DESIRE_NONE)
	end
	if activeMode == BOT_MODE_EVASIVE_MANEUVERS or bot._towerEscapeUntil ~= nil then
		local okEscape, towerEscape = pcall(TowerEscapeDesire)
		if not okEscape then
			if not bot._towerEscapeErr then
				-- Once per bot: a broken rule must not take the retreat desire down with it.
				bot._towerEscapeErr = true
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s tower-escape error=%s",
						DotaTime(),
						HeroName(),
						tostring(towerEscape)
					)
				)
			end
			bot._towerEscapeUntil = nil
			towerEscape = 0
		end
		if towerEscape > 0 then
			return RetreatTag(145, towerEscape)
		end
	end
	if activeMode == BOT_MODE_EVASIVE_MANEUVERS or bot._overEvasiveUntil ~= nil then
		local overEvasive = OverEvasiveDesire()
		if overEvasive > 0 then
			return RetreatTag(144, overEvasive)
		end
		if activeMode == BOT_MODE_EVASIVE_MANEUVERS then
			return RetreatTag(142, BOT_MODE_DESIRE_NONE)
		end
	end
	-- Disarmed in a fight: game 029, 29:25, Mirana, disarmed by Techies' Reactive Tazer, 46% HP,
	-- 4 enemies near, stood idle in attack mode (0.95). 2+ enemy heroes within 1200 under 60% HP,
	-- or 1 under 35%: retreat, above the attack mode.
	-- Bex (#406, live match 9142687804 ~14:00): skip while The Howling Mass is up (Mass does not right-click;
	-- Shriek self-disarms) or her intentional Shriek is tracked. Tag 143 then broke the Mass hold and steered
	-- her to the fountain while the team was winning. Real danger / hard-retreat still apply.
	if bot:IsDisarmed() and not bot:HasModifier("modifier_bex_howling_mass") and bot._bexShriek == nil then
		local enemyCount = #(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {})
		local hpNow = Fu.GetHP(bot)
		if enemyCount >= 2 and hpNow < 0.6 or enemyCount >= 1 and hpNow < 0.35 then
			return RetreatTag(143, 0.98)
		end
	end
	Retreat.Step("retreat.read")
	hpRatio = Fu.GetHP(bot)
	mpRatio = Fu.GetMP(bot)
	botName = bot:GetUnitName()
	botHealth = bot:GetHealth()
	healthRegen = bot:GetHealthRegen()
	manaRegen = bot:GetManaRegen()
	botLocation = bot:GetLocation()
	botTarget = Fu.GetProperTarget(bot)
	botLevel = bot:GetLevel()
	allyAncient = GetAncient(GetTeam())
	enemyAncient = GetAncient(GetOpposingTeam())
	RefreshNearby()
	allyHeroes = nearby.allyHeroes
	enemyHeroes = nearby.enemyHeroes
	Retreat.BuybackStandTick()
	local allyTowers = nearby.allyTowers1200
	local enemyTowers = nearby.enemyTowers1200
	local enemyLaneCreeps = nearby.enemyLaneCreeps1200
	local weAreStronger = Fu.WeAreStronger(bot, 1600)
	local isInTeamFight = Fu.IsInTeamFight(bot, 1200)
	-- Since when, and in which mode, the bot stands inside the nearest enemy tower's range (the tower stop lines'
	-- inside= / inMode=). Here, ahead of the early returns, so a walk-in during a push counts too. Game 068: 9 of 48
	-- stops died within 5s, 7 of them chase-stops with the tower already shooting at 198-468; read whether a stop
	-- comes late (long inside, walked in by push or attack) or turns the bot into the enemies.
	Retreat.Step("retreat.tower")
	local insideTower = enemyTowers ~= nil and enemyTowers[1] or nil
	if Fu.IsValidBuilding(insideTower) then
		local okRange, rawRange = pcall(function()
			return insideTower:GetAttackRange()
		end)
		local insideRange = (okRange and type(rawRange) == "number" and rawRange > 0) and rawRange or 700
		if GetUnitToUnitDistance(bot, insideTower) > insideRange then
			insideTower = nil
		end
	else
		insideTower = nil
	end
	if insideTower == nil then
		bot._towerInside = nil
	elseif bot._towerInside == nil or bot._towerInside.name ~= insideTower:GetUnitName() then
		bot._towerInside = { name = insideTower:GetUnitName(), since = DotaTime(), mode = activeMode or -1 }
	end
	-- A live tower hold (after chase-stop / tower-entry-stop / tower-approach-stop) runs ahead of the NONE returns
	-- below (team push, 3+ allies and no enemy hero, ...). It ran only from Retreat.ShouldRun (tag 383), so any of them
	-- let attack or push walk the bot back in: game 065, t=944-948, Dark Willow's hold flipped retreat 1.10 /
	-- attack 0.65 / push 0.90 and ran out with her inside the zone. Game 067: it sat below the early NONE returns
	-- (tags 243/246 and others), so in some thinks it never ran - Undying's siege end (t=1379-1380, Death Prophet and
	-- Clinkz with him) printed no tower-hold-end; now it runs right after the nearby lists are read.
	if bot._towerChaseHold ~= nil and not bot:IsChanneling() then
		local holdRun = Retreat.TowerChaseHoldRun()
		if holdRun > 0 then
			-- A latched hold with the bot inside the zone and no team finish: the top desire (#305 item 4, maintainer
			-- decision Q5; DiveRules.TowerHoldTop). Game 314 t=1256: Valve's attack mode at 1.13 outbid the 1.10.
			local hold = bot._towerChaseHold
			if hold ~= nil and hold.top == true then
				return RetreatTag(250, DiveRules.HOLD_TOP_DESIRE)
			end
			return RetreatTag(250, BOT_DESIRE_OVERRIDE * 1.1)
		end
	end
	-- A hard retreat in progress (below) keeps priority over the rules in between.
	if bot._hardRetreatUntil ~= nil then
		local held, heldTag = HardRetreatDesire(hpRatio >= 0.4 and AncientLastStand())
		if held > 0.9 then
			return RetreatTag(heldTag, held)
		end
	end
	-- Abort early tower-dive chase (e.g. gold-rune bait under T1).
	local towerDiveRetreat = Retreat.RetreatWhenTowerTargetedDesire()
	if towerDiveRetreat > 0 then
		return RetreatTag(166, towerDiveRetreat)
	end
	-- Summons and illusions chewing on us: spiderlings, golems, eidolons, illusions whose next
	-- 5s of damage is a big share of our HP. This check existed but nothing called it, so a
	-- hero stood in a spiderling swarm until its HP alone was low enough to retreat.
	Retreat.Step("retreat.unit")
	local unitRun = Retreat.GetUnitDesire(1000)
	if unitRun > 0 then
		if DotaTime() >= (bot._unitRunLogAt or -999) then
			bot._unitRunLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s summons desire=%.2f by=%s hp=%.2f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					unitRun,
					tostring(bot._unitRunBy),
					hpRatio
				)
			)
		end
		return RetreatTag(184, unitRun)
	end
	-- Roshan on a bot that is not doing Roshan (game 050, 29:49: the few-hitters drop left Puck 303 from Roshan in
	-- push mode with Roshan hitting her, and she died in the pit). Walk out, above push (0.95).
	do
		local roshanHandle = Fu.Utils.GameStates and Fu.Utils.GameStates.roshHandle
		if roshanHandle == nil or roshanHandle:IsNull() or not roshanHandle:IsAlive() then
			roshanHandle = nil
			for _, creep in pairs(bot:GetNearbyNeutralCreeps(900) or {}) do
				if creep ~= nil and not creep:IsNull() and creep:GetUnitName() == "npc_dota_roshan" then
					roshanHandle = creep
				end
			end
		end
		-- Under 60% HP only: a healthy bot fighting heroes at the pit is not pulled out by one swat.
		if
			roshanHandle ~= nil
			and hpRatio < 0.6
			and activeMode ~= BOT_MODE_ROSHAN
			and roshanHandle:GetAttackTarget() == bot
		then
			if DotaTime() >= (bot._roshAggroLogAt or -999) then
				bot._roshAggroLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s roshan-aggro hp=%.2f mode=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						hpRatio,
						activeMode
					)
				)
			end
			return RetreatTag(185, 0.96)
		end
	end
	Retreat.Step("retreat.hard")
	local lastStand = hpRatio >= 0.4 and AncientLastStand()
	local hardRetreat, hardRetreatTag = HardRetreatDesire(lastStand)
	if hardRetreat > 0 then
		return RetreatTag(hardRetreatTag, hardRetreat)
	end
	if
		activeMode == BOT_MODE_ROSHAN
		and not Fu.IsRoshanAlive()
		-- Was a bare distance (always true): any bot in Roshan mode anywhere retreated once Roshan was dead.
		and GetUnitToLocationDistance(bot, Fu.GetCurrentRoshanLocation()) < 1600
		and IsLocationVisible(Fu.GetCurrentRoshanLocation())
	then
		if not nearby.aegisNearby1200 then
			return RetreatTag(211, BOT_MODE_DESIRE_MODERATE)
		end
	end
	-- Pit leave (tag 217) only for a bot in a Roshan fight: in Roshan mode, hitting Roshan or hit by him in the last
	-- 5s, or already sent out of this fight (RetreatRules.RoshanLeaveApplies; game 065: it fired for lane bots near
	-- the pit and for Primal Beast after Roshan died, cutting their creep-low holds). In the fight the creep-low rule
	-- runs first, so its 0.98 (and the src=roshan hold near the pit) is not cut to 0.70.
	Retreat.Step("retreat.roshan")
	local roshanPit = Fu.GetCurrentRoshanLocation()
	local nearPit = roshanPit ~= nil and GetUnitToLocationDistance(bot, roshanPit) < 2500
	local roshanHandle = Fu.Utils.GameStates and Fu.Utils.GameStates.roshHandle
	local roshanSeenAlive = Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive()
	if nearPit then
		local attackTarget = bot:GetAttackTarget()
		if
			activeMode == BOT_MODE_ROSHAN
			or attackTarget ~= nil and Fu.IsRoshan(attackTarget)
			or roshanSeenAlive and roshanHandle:GetAttackTarget() == bot
		then
			bot._roshanFightAt = DotaTime()
		end
	end
	if Fu.ShouldLeaveRoshanFight(bot) then
		-- Fu.IsRoshanAlive goes by the kill time and a fixed respawn time; a Roshan seen alive counts too (he can be
		-- back before that time runs out).
		local roshanAlive = roshanSeenAlive or Fu.IsRoshanAlive()
		local applies, leaveWhy = RetreatRules.RoshanLeaveApplies(
			nearPit,
			roshanAlive,
			DotaTime() - (bot._roshanFightAt or -999),
			bot._roshLeaveLatched == true
		)
		if not roshanAlive then
			bot._roshLeaveLatched = nil
		end
		if applies then
			local roshanLow = CreepLowDesire(true)
			local leaveDesire = math.max(BOT_MODE_DESIRE_ABSOLUTE, roshanLow)
			if not bot._roshLeaveLatched or DotaTime() >= (bot._roshLeaveLogAt or -999) then
				bot._roshLeaveLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s rosh-leave why=%s hp=%.2f desire=%.2f creepLow=%.2f mode=%d rosh=%.2f",
						DotaTime(),
						HeroName(),
						leaveWhy,
						hpRatio,
						leaveDesire,
						roshanLow,
						activeMode or -1,
						bot._roshLeaveRoshHp or -1
					)
				)
			end
			bot._roshLeaveLatched = true
			return RetreatTag(217, leaveDesire)
		end
		-- On a change of reason, else every 15s (a hurt laner near the pit would repeat it).
		if
			leaveWhy ~= "far"
			and (leaveWhy ~= bot._roshLeaveSkipWhy or DotaTime() >= (bot._roshLeaveSkipLogAt or -999))
		then
			bot._roshLeaveSkipWhy = leaveWhy
			bot._roshLeaveSkipLogAt = DotaTime() + 15
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s rosh-leave-skip why=%s hp=%.2f dist=%d mode=%d",
					DotaTime(),
					HeroName(),
					leaveWhy,
					hpRatio,
					math.floor(GetUnitToLocationDistance(bot, roshanPit)),
					activeMode or -1
				)
			)
		end
	else
		bot._roshLeaveLatched = nil
	end
	if
		Fu.IsDoingRoshan(bot)
		and bot:WasRecentlyDamagedByAnyHero(2.0)
		and not Fu.WeAreStronger(bot, 1200)
		and (Fu.GetEnemyCount(bot, 1400) >= 1 or #(Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 1400) or {}) >= 1)
	then
		return RetreatTag(229, BOT_MODE_DESIRE_ABSOLUTE)
	end
	if Fu.IsDoingRoshan(bot) or Fu.IsDoingTormentor(bot) then
		-- Roshan's hits count as creep hits: the low-HP creep rule runs before the exemption (game 063, #145). Not for
		-- Huskar (he wants to be low; the HP rewrite for him comes later, and Fu.ShouldLeaveRoshanFight skips him too).
		if botName ~= "npc_dota_hero_huskar" then
			local roshanLow = CreepLowDesire(true)
			if roshanLow > 0 then
				return RetreatTag(231, roshanLow)
			end
		end
		if hpRatio > 0.2 then
			return RetreatTag(232, BOT_MODE_DESIRE_NONE)
		end
	end
	Retreat.Step("retreat.ancient")
	local enemiesAroundAncient = Fu.GetEnemiesAroundAncient(bot, 3200)
	if enemiesAroundAncient > 0 then
		local ancientLocation = GetAncient(bot:GetTeam()):GetLocation()
		local ancientDistance = GetUnitToLocationDistance(bot, ancientLocation)
		if ancientDistance < 4000 then
			local aliveAllies = Fu.GetNumOfAliveHeroes(false)
			local aliveEnemies = Fu.GetNumOfAliveHeroes(true)
			-- #140: only a bot that is not hurt stays (RetreatRules.AncientStay); a hurt one heals in the fountain.
			-- [SHy-RETREAT] ancient-stay-hurt / -healed / -died (Retreat.AncientStayAfter).
			local hurt = Retreat.LastStandRules.Hurt(bot._ancientStayHurt ~= nil, hpRatio)
			local stayTag, stayBefore = RetreatRules.AncientStay(hpRatio, hurt, aliveAllies, aliveEnemies)
			if stayTag == 243 then
				return RetreatTag(243, BOT_MODE_DESIRE_NONE)
			end
			if stayTag == 246 then
				return RetreatTag(246, BOT_MODE_DESIRE_LOW)
			end
			if hurt and aliveEnemies <= aliveAllies + 1 and bot._ancientStayHurt == nil then
				bot._ancientStayHurt = {
					at = DotaTime(),
					was = stayBefore or 0,
					hp = hpRatio,
					allies = aliveAllies,
					enemies = aliveEnemies,
					ancientDist = ancientDistance,
					units = enemiesAroundAncient,
					deaths = Retreat.HeroDeaths(),
					-- Logged only when the old rule would have held it (was=243 / 246).
					pending = stayBefore ~= nil and DotaTime() >= (bot._ancientStayLogAt or -999),
				}
			end
		end
	end
	Retreat.Step("retreat.heroRules")
	if Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot) and hpRatio > 0.5 then
		local nearbyAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}
		if #nearbyAllies >= 2 then
			return RetreatTag(254, BOT_MODE_DESIRE_NONE)
		end
	end
	if (bot.isBear or botName == "npc_dota_hero_lone_druid_bear") and not Fu.IsEarlyGame() then
		if hpRatio >= 0.3 then
			local nearbyAllies = bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}
			if #nearbyAllies >= 2 then
				return RetreatTag(261, BOT_MODE_DESIRE_NONE)
			end
		end
	end
	if
		hpRatio > 0.3
		and #allyHeroes >= 3
		and #enemyHeroes == 0
		and not bot:WasRecentlyDamagedByAnyHero(1.0)
		and not bot:WasRecentlyDamagedByTower(1.0)
	then
		return RetreatTag(272, BOT_MODE_DESIRE_NONE)
	end
	if isInTeamFight and botName == "npc_dota_hero_skeleton_king" and botLevel >= 6 then
		local reincarnationAbility = bot:GetAbilityByName("skeleton_king_reincarnation")
		if reincarnationAbility:GetCooldownTimeRemaining() <= 1.0 and bot:GetMana() >= 160 then
			return RetreatTag(277, BOT_MODE_DESIRE_NONE)
		end
	end
	if DotaTime() < 0 and hpRatio < 1 then
		for _, enemyHero in pairs(enemyHeroes) do
			if Fu.IsValidHero(enemyHero) and not enemyHero:IsBot() then
				return RetreatTag(283, RemapValClamped(hpRatio, 1, 0.1, BOT_MODE_DESIRE_HIGH, BOT_MODE_DESIRE_ABSOLUTE))
			end
		end
	end
	if botName == "npc_dota_hero_lone_druid" and DotaTime() > 25 and DotaTime() < loneDruidAegisAt + 6.5 then
		return RetreatTag(288, 3.33)
	end
	local roshanLocation = Fu.GetCurrentRoshanLocation()
	if
		botName == "npc_dota_hero_lone_druid"
		and activeMode == BOT_MODE_ITEM
		-- Was a bare distance (always true); the Aegis check below looks within 1200 of the bot.
		and GetUnitToLocationDistance(bot, roshanLocation) < 1200
		and IsLocationVisible(roshanLocation)
	then
		if nearby.aegisNearby1200 then
			loneDruidAegisAt = DotaTime()
			return RetreatTag(299, 3.33)
		end
	end
	if
		bot:HasModifier("modifier_fountain_fury_swipes_damage_increase")
		or not isInTeamFight and Fu.IsTargetedByEnemyWithModifier(
			enemyHeroes,
			"modifier_skeleton_king_reincarnation_scepter_active"
		)
		or not isInTeamFight
			and Fu.IsTargetedByEnemyWithModifier(enemyHeroes, "modifier_item_helm_of_the_undying_active")
	then
		return RetreatTag(307, BOT_MODE_DESIRE_ABSOLUTE)
	end
	-- A trancing Troll cannot die to damage. Trading hits only feeds his lifesteal.
	for _, enemyHero in pairs(enemyHeroes) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:HasModifier("modifier_troll_warlord_battle_trance")
			and enemyHero:GetAttackTarget() == bot
			and not Fu.IsDisabled(enemyHero)
			and not enemyHero:IsDisarmed()
			and not bot:HasModifier("modifier_ghost_state")
			and hpRatio < 0.85
		then
			return RetreatTag(320, RemapValClamped(hpRatio, 0.85, 0.3, BOT_MODE_DESIRE_HIGH, BOT_MODE_DESIRE_ABSOLUTE))
		end
	end
	if
		bot:HasModifier("modifier_doom_bringer_doom_aura_enemy")
			and (#enemyHeroes > 0 or #enemyHeroes > #allyHeroes + 1)
		or bot:HasModifier("modifier_razor_static_link_debuff") and Fu.IsUnitNearby(
			bot,
			enemyHeroes,
			700,
			"npc_dota_hero_razor",
			true
		) and #enemyHeroes >= #allyHeroes
		or bot:HasModifier("modifier_ursa_fury_swipes_damage_increase") and not isInTeamFight and Fu.IsUnitNearby(
			bot,
			enemyHeroes,
			700,
			"npc_dota_hero_ursa",
			true
		)
		or bot:HasModifier("modifier_ice_blast") and not isInTeamFight and #enemyHeroes > #allyHeroes
	then
		return RetreatTag(335, BOT_MODE_DESIRE_ABSOLUTE)
	end
	if botName == "npc_dota_hero_huskar" and not bot:HasModifier("modifier_item_spirit_vessel_damage") then
		local berserkersBloodAbility = bot:GetAbilityByName("huskar_berserkers_blood")
		if berserkersBloodAbility and berserkersBloodAbility:IsTrained() and berserkersBloodAbility:GetLevel() >= 3 then
			-- Game 105 fix (#330): not right after a retreat or a leave, nor with an enemy hero seen within 2000 in
			-- the last 5s outside the attack mode (RetreatRules.HuskarHpRewrite; 22:51 he pushed at hp 0.27 / 0.09 and
			-- Sniper killed him).
			-- The last retreat or leave: bot._bbRewriteHoldAt, kept in GetDesire.
			local now = DotaTime()
			local lastRetreat = bot._bbRewriteHoldAt or -999
			local hasArmlet = Fu.HasItem(bot, "item_armlet")
			local seenNear = 0
			if hpRatio > 0.2 and healthRegen > 30 or hpRatio < 0.3 and #enemyHeroes == 0 and hasArmlet then
				seenNear = #Fu.GetLastSeenEnemiesNearLoc(
					bot:GetLocation(),
					RetreatRules.HUSKAR_REWRITE_SEEN,
					RetreatRules.HUSKAR_REWRITE_WAIT
				)
			end
			local hpBefore = hpRatio
			local rewrite, rewriteWhy, rewriteBlock = RetreatRules.HuskarHpRewrite(
				hpRatio,
				healthRegen,
				hasArmlet,
				#enemyHeroes,
				lastRetreat > -999 and now - lastRetreat or nil,
				seenNear,
				activeMode == BOT_MODE_ATTACK
			)
			if rewrite then
				hpRatio = 1
			end
			-- [SHy-RETREAT] bb-rewrite: on a change of why / block, at most once a second (regen above 30 over 20% HP
			-- holds in the fountain too, so no repeat while nothing changes).
			if rewriteWhy ~= nil then
				local state = rewriteWhy
					.. "/"
					.. tostring(rewriteBlock)
					.. "/"
					.. tostring(activeMode == BOT_MODE_ATTACK)
				if state ~= bot._huskarRewriteLast and now >= (bot._huskarRewriteChangeAt or -999) then
					bot._huskarRewriteChangeAt = now + 1
					bot._huskarRewriteLast = state
					pcall(
						print,
						string.format(
							"[SHy-RETREAT] t=%.0f %s bb-rewrite why=%s apply=%s block=%s hp=%.2f regen=%.1f enemies=%d seen=%d since=%.1f mode=%d",
							now,
							HeroName(),
							rewriteWhy,
							rewrite and "yes" or "no",
							rewriteBlock or "-",
							hpBefore,
							healthRegen or 0,
							#enemyHeroes,
							seenNear,
							lastRetreat > -999 and now - lastRetreat or -1,
							activeMode or -1
						)
					)
				end
			end
		end
	end
	-- Before tag 350 (0.6 within 4000 of the fountain, below attack), after the Huskar HP rewrite above.
	Retreat.Step("retreat.creepLow")
	local creepLow = CreepLowDesire()
	if creepLow > 0 then
		return RetreatTag(340, creepLow)
	end
	Retreat.Step("retreat.fountain")
	if bot:DistanceFromFountain() <= 4000 and not isInTeamFight then
		if hpRatio <= 0.6 or mpRatio < 0.4 then
			if lastStand then
				LastStandLog("350")
			else
				return RetreatTag(350, BOT_MODE_DESIRE_VERYHIGH)
			end
		end
	end
	if bot:HasModifier("modifier_fountain_aura_buff") then
		local isAncientUnderAttack = enemiesAroundAncient and enemiesAroundAncient > 0
		if isAncientUnderAttack then
			if hpRatio <= 0.5 then
				return RetreatTag(357, BOT_MODE_DESIRE_ABSOLUTE)
			end
		elseif hpRatio <= 0.9 or mpRatio <= 0.8 and botName ~= "npc_dota_hero_huskar" then
			-- Topping up in the fountain while the Ancient is being killed: leave above 60% HP.
			if lastStand and hpRatio > 0.6 then
				LastStandLog("360")
			else
				return RetreatTag(360, BOT_MODE_DESIRE_ABSOLUTE)
			end
		end
		-- Not in the last stand (#294): a bot that bought back for the Ancient respawns here, its T4s up.
		-- Game 243 t=3924: Techies read 0.53 here at full HP; his base defend read 0.30-0.55 at t=3885 and t=3905.
		if #enemyHeroes > #allyHeroes and not weAreStronger and not Fu.CanBeAttacked(allyAncient) and not lastStand then
			return RetreatTag(363, BOT_MODE_DESIRE_HIGH)
		end
	end
	-- Game 103 fix (#330 item 1): tag 369 held 2s from its start (RetreatRules.CreepAggroHold); it dropped on the next
	-- think once retreat was active (no longer going on a hero), 14 swaps with attack in 18s (Dark Willow 8:39-8:57). The
	-- start returns here as before; the held seconds are a floor at the end (tag 533), so the run (374 / 383) and
	-- complete-item (388) rules below still come first.
	local creepAggroHeld = false
	if Fu.IsInLaningPhase() or Fu.IsEarlyGame() and hpRatio < 0.35 then
		local nearbyCreeps = bot:GetNearbyCreeps(600, true)
		local creepAggro, started
		creepAggro, bot._creepAggroUntil, started = RetreatRules.CreepAggroHold(
			DotaTime(),
			bot._creepAggroUntil,
			Fu.IsGoingOnSomeone(bot)
				and #nearbyCreeps >= 4
				and bot:WasRecentlyDamagedByCreep(3.0)
				-- One owner for a creep wave on the bot (PR #387, lane_creep_wave_rules.lua): its held act=fight keeps the
				-- bot hitting the wave, so this hold does not start against it (test game on df7ed7d, Templar Assassin
				-- t=265-272: creep-aggro-hold and the lane rules flipped her 6 times in 15s). Nil until #387 merges.
				and not (bot._creepWave ~= nil and bot._creepWave.act == "fight")
		)
		creepAggroHeld = creepAggro and not started
		if creepAggro and started then
			if DotaTime() >= (bot._creepAggroLogAt or -999) then
				bot._creepAggroLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-RETREAT] t=%.0f %s creep-aggro-hold start creeps=%d hp=%.2f mode=%d hold=%.0f",
						DotaTime(),
						HeroName(),
						#nearbyCreeps,
						hpRatio,
						activeMode or -1,
						RetreatRules.CREEP_AGGRO_HOLD
					)
				)
			end
			return RetreatTag(369, BOT_MODE_DESIRE_VERYHIGH)
		end
	else
		bot._creepAggroUntil = nil
	end
	if bot:IsAlive() and not bot:HasModifier("modifier_fountain_aura_buff") then
		if runStartTime ~= 0 and DotaTime() < runStartTime + runDuration then
			return RetreatTag(374, BOT_DESIRE_OVERRIDE * 1.1)
		else
			runStartTime = 0
		end
		runDuration = Retreat.ShouldRun()
		if runDuration ~= 0 then
			if runStartTime == 0 then
				runStartTime = DotaTime()
			end
			return RetreatTag(383, BOT_DESIRE_OVERRIDE * 1.1)
		end
	end
	Retreat.Step("retreat.completeItem")
	local completeItemDesire = Retreat.ConsiderCompleteItem()
	if completeItemDesire > 0 then
		return RetreatTag(388, completeItemDesire)
	end
	Retreat.Step("retreat.counts")
	local enemyCount = #enemyHeroes
	local allyCount = #allyHeroes
	local recentlySeenEnemies = 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if
					lastSeen ~= nil
					and GetUnitToLocationDistance(bot, lastSeen.location) <= 3200
					and lastSeen.time_since_seen <= 5.0
				then
					recentlySeenEnemies = recentlySeenEnemies + 1
				end
			end
		end
	end
	enemyCount = Max(enemyCount, recentlySeenEnemies)
	enemyCount = enemyCount + nearby.enemyNearbyExtra
	allyCount = allyCount + nearby.allyNearbyExtra
	if
		Fu.IsInLaningPhase()
		and Fu.IsValidBuilding(allyTowers[1])
		and bot:HasModifier("modifier_tower_aura_bonus")
		and #enemyLaneCreeps <= 1
	then
		allyCount = allyCount + 1
	end
	for _, allyHero in pairs(allyHeroes) do
		if
			Fu.IsValidHero(allyHero)
			and not allyHero:IsIllusion()
			and GetUnitToUnitDistance(bot, allyHero) / allyHero:GetCurrentMovementSpeed() <= 6.0
		then
			if Fu.IsHaveAegis(allyHero) then
				allyCount = allyCount + 1
			end
			if allyHero:GetUnitName() == "npc_dota_hero_skeleton_king" then
				local reincarnationAbility = allyHero:GetAbilityByName("skeleton_king_reincarnation")
				if
					reincarnationAbility
					and reincarnationAbility:IsTrained()
					and reincarnationAbility:GetCooldownTimeRemaining() == 0
					and allyHero:GetMana() > reincarnationAbility:GetManaCost() * 1.5
				then
					allyCount = allyCount + 1
				end
			end
		end
	end
	Retreat.Step("retreat.score")
	hpRatio = Clamp(hpRatio + healthRegen * 5.0 / bot:GetMaxHealth(), 0, 1)
	mpRatio = Clamp(mpRatio + manaRegen * 5.0 / math.max(1, bot:GetMaxMana()), 0, 1)
	local healthScore = 0
	if botName == "npc_dota_hero_medusa" then
		local effectiveHealth = botHealth - bot:GetMana() * 0.98 * (2 + 0.1 * botLevel)
		local maxEffectiveHealth = bot:GetMaxHealth() - bot:GetMaxMana() * 0.98 * (2 + 0.1 * botLevel)
		healthScore = effectiveHealth / maxEffectiveHealth * 0.2 + mpRatio * 0.8
	elseif botName == "npc_dota_hero_huskar" then
		healthScore = hpRatio
	else
		healthScore = hpRatio * 0.8 + mpRatio * 0.2
	end
	local maxDesire = GetAdjustedDesireValue(1)
	healthScore = RemapValClamped(healthScore, 0, 1, 0, maxDesire)
	local desire = maxDesire - (healthScore + maxDesire - maxDesire * (1 - healthScore ^ 2 / maxDesire) ^ 4) / 2
	if enemyCount > 0 then
		if enemyCount - allyCount > 0 then
			desire = desire + (enemyCount - allyCount) * GetAdjustedDesireValue(BOT_MODE_DESIRE_HIGH) / 4
		end
		if not weAreStronger and enemyCount >= allyCount then
			desire = desire + GetAdjustedDesireValue(0.25)
		end
		if allyCount >= enemyCount or weAreStronger then
			if
				bot:HasModifier("modifier_oracle_false_promise_timer")
				and Fu.GetModifierTime(bot, "modifier_oracle_false_promise_timer") > 2.0
				and Fu.IsUnitNearby(bot, allyHeroes, 1200, "npc_dota_hero_oracle", true)
			then
				desire = desire - GetAdjustedDesireValue(0.25)
			end
			if
				bot:HasModifier("modifier_dazzle_shallow_grave")
				and Fu.GetModifierTime(bot, "modifier_dazzle_shallow_grave") >= 2.0
				and Fu.IsUnitNearby(bot, allyHeroes, 1200, "npc_dota_hero_dazzle", true)
			then
				desire = desire - GetAdjustedDesireValue(0.2)
			end
			if bot:HasModifier("modifier_item_satanic_unholy") then
				desire = desire - GetAdjustedDesireValue(0.3)
			end
			-- Monkey King's Jingu charges: 20-80% lifesteal on hits, so stay in while above 20% HP.
			if bot:HasModifier("modifier_monkey_king_quadruple_tap_bonuses") and Fu.GetHP(bot) > 0.2 then
				desire = desire - GetAdjustedDesireValue(0.2)
			end
			local shadowDanceAbility = bot:GetAbilityByName("slark_shadow_dance")
			if
				Fu.CanCastAbility(shadowDanceAbility)
				or shadowDanceAbility ~= nil and shadowDanceAbility:IsTrained() and shadowDanceAbility:GetCooldownTimeRemaining() <= 3 and bot:GetMana() >= 150
				or bot:HasModifier("modifier_slark_shadow_dance")
					and Fu.GetModifierTime(bot, "modifier_slark_shadow_dance") > 1.5
			then
				desire = desire - GetAdjustedDesireValue(0.3)
			end
		end
	end
	Retreat.Step("retreat.highGround")
	local enemiesOnHighGround = Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam())
	if enemiesOnHighGround > 0 and allyCount < 5 then
		local ancientDistance = GetUnitToUnitDistance(bot, allyAncient)
		if ancientDistance < 5000 then
			local aliveAllies = Fu.GetNumOfAliveHeroes(false)
			local aliveEnemies = Fu.GetNumOfAliveHeroes(true)
			if aliveEnemies > aliveAllies or not weAreStronger then
				local extraDesire = 0.15 + Max(0, enemiesOnHighGround - aliveAllies) * 0.05
				-- Not for a healthy defender with an ally beside it (game 102: Keeper of the Light and Huskar swapped
				-- defend / retreat 11-13 times at full or 70%+ HP while enemies stood on our high ground).
				local ownHp = bot:GetHealth() / Max(1, bot:GetMaxHealth())
				local alliesNear = 0
				for _, allyHero in pairs(allyHeroes) do
					if
						Fu.IsValidHero(allyHero)
						and not allyHero:IsIllusion()
						and allyHero:GetPlayerID() ~= bot:GetPlayerID()
						and GetUnitToUnitDistance(bot, allyHero) <= RetreatRules.HG_DEFEND_ALLY_RADIUS
					then
						alliesNear = alliesNear + 1
					end
				end
				local defendAgo = bot._retreatDefendAt ~= nil and DotaTime() - bot._retreatDefendAt or nil
				-- Game 103 fix (#330 item 24): no skip while the enemy heroes on our high ground outnumber us, the bot
				-- counted ([SHy-RETREAT] hg-bonus-keep why=outnumbered).
				local wouldSkip = RetreatRules.SkipHighGroundBonus(ownHp, defendAgo, alliesNear)
				local skipBonus = wouldSkip
					and RetreatRules.SkipHighGroundBonus(ownHp, defendAgo, alliesNear, enemiesOnHighGround)
				if wouldSkip and not skipBonus and DotaTime() >= (bot._retreatHgKeepLogAt or -999) then
					bot._retreatHgKeepLogAt = DotaTime() + 3
					pcall(
						print,
						string.format(
							"[SHy-RETREAT] t=%.0f %s hg-bonus-keep why=outnumbered bonus=%.2f desire=%.2f hp=%.2f allies=%d hgEnemies=%d mode=%d",
							DotaTime(),
							HeroName(),
							GetAdjustedDesireValue(extraDesire),
							desire,
							ownHp,
							alliesNear,
							enemiesOnHighGround,
							activeMode or -1
						)
					)
				end
				if skipBonus then
					-- The duel hold (duel_rules.lua RetreatHold) would put 95% of the bonus desire back while a hero
					-- hits the bot (Keeper t=1372 / 1378: retreat-hold held=0.49 / 0.60 at 69-73% HP). Only a held
					-- desire under HG_DEFEND_HOLD_MAX: a held leave lift (0.75-0.98) stays.
					local heldRetreat = bot._retreatHeldDesire
					if heldRetreat ~= nil and (heldRetreat.d or 0) < RetreatRules.HG_DEFEND_HOLD_MAX then
						bot._retreatHeldDesire = nil
					end
					if DotaTime() >= (bot._retreatHgSkipLogAt or -999) then
						bot._retreatHgSkipLogAt = DotaTime() + 3
						pcall(
							print,
							string.format(
								"[SHy-RETREAT] t=%.0f %s hg-bonus-skip bonus=%.2f desire=%.2f hp=%.2f defendAgo=%.1f allies=%d hgEnemies=%d mode=%d",
								DotaTime(),
								HeroName(),
								GetAdjustedDesireValue(extraDesire),
								desire,
								ownHp,
								defendAgo,
								alliesNear,
								enemiesOnHighGround,
								activeMode or -1
							)
						)
					end
				else
					desire = desire + GetAdjustedDesireValue(extraDesire)
				end
			end
		end
	end
	Retreat.Step("retreat.final")
	if bot:DistanceFromFountain() > 4000 then
		if enemyCount == 0 and recentlySeenEnemies == 0 and #enemyTowers == 0 then
			desire = desire - GetAdjustedDesireValue(0.25)
		end
	end
	if Fu.IsInLaningPhase() then
		if
			not bot:WasRecentlyDamagedByAnyHero(3.0)
			and (not bot:WasRecentlyDamagedByCreep(2.0) and hpRatio > 0.2)
			and (not bot:WasRecentlyDamagedByTower(2.0) and hpRatio > 0.2)
			and bot:DistanceFromFountain() > 4000
			and #Fu.GetHeroesTargetingUnit(enemyHeroes, bot) == 0
		then
			if
				hpRatio > 0.25
				or healthRegen > 20
				or bot:HasModifier("modifier_tango_heal")
				or bot:HasModifier("modifier_flask_healing")
				or bot:HasModifier("modifier_juggernaut_healing_ward_heal")
				or bot:HasModifier("modifier_item_urn_heal")
				or bot:HasModifier("modifier_item_spirit_vessel_heal")
			then
				desire = desire - GetAdjustedDesireValue(0.25)
			end
		end
	end
	if
		not Fu.IsInLaningPhase()
		and not bot:WasRecentlyDamagedByAnyHero(3.0)
		and not bot:WasRecentlyDamagedByTower(2.0)
		and hpRatio > 0.4
		and enemyCount == 0
	then
		desire = desire - GetAdjustedDesireValue(0.2)
	end
	if bot:HasModifier("modifier_slark_shadow_dance_passive_regen") then
		desire = desire - GetAdjustedDesireValue(0.25)
	end
	if creepAggroHeld and desire < BOT_MODE_DESIRE_VERYHIGH then
		return RetreatTag(369, BOT_MODE_DESIRE_VERYHIGH)
	end
	return RetreatTag(533, Clamp(desire, 0.0, BOT_MODE_DESIRE_ABSOLUTE))
end
-- A kill he is committed to: his target is in reach (attack range + 200) and disabled or below
-- 40% HP, and he either has Satanic's Unholy Rage on or 35%+ HP. The enemy-base run rules
-- below (barracks nearby, close to their Ancient) used to fire anyway, with no HP check: game
-- 020, 58:46-58:56, Nature's Prophet had Lina trapped under their T3, popped Satanic and ran
-- (retreat line 383 at 98% HP), then died.
local function IsCommittedKill()
	if not Fu.IsValidHero(botTarget) or not Fu.CanBeAttacked(botTarget) or Fu.IsSuspiciousIllusion(botTarget) then
		return false
	end
	if GetUnitToUnitDistance(bot, botTarget) > bot:GetAttackRange() + 200 then
		return false
	end
	if not (Fu.IsDisabled(botTarget) or Fu.GetHP(botTarget) < 0.4) then
		return false
	end
	return bot:HasModifier("modifier_item_satanic_unholy")
		or bot:HasModifier("modifier_monkey_king_quadruple_tap_bonuses") and Fu.GetHP(bot) >= 0.2
		or Fu.GetHP(bot) >= 0.35
end
-- After the early game (the #83 anti-dive below covers the first 12 minutes): an enemy tower is shooting this
-- bot outside a push, or the bot is about to follow its hero target into the tower's range. Stop the chase unless
-- the target dies within the tower's next 2 shots and the bot has the HP for them and for the enemy heroes near
-- (bots/lib/systems/dive_rules.lua). Game 048, 17:30: Skywrath chased Sniper past Dire's mid T1 in attack mode and
-- took the tower from t=1058 (he died at t=1069 after leaving push and evasive under it; the chase itself ended in a
-- kill, so this rule would most likely have said "dive"). Tower range, damage and interval are read from the tower
-- (pcall: GetAttackRange / GetSecondsPerAttack on a building are not in docs/BOT_API_RUNTIME.md; the log prints what
-- was used). After a stop the bot keeps out of that tower's range + 200 for 9s (TowerChaseHoldRun). Returns the run
-- time (2.88s, as the early rule; 0.5s per hold check) or 0.
-- On the module table: GetDesireHelper (above) runs the hold ahead of its early NONE returns too.
local PUSH_LANE_SUFFIX = {
	[BOT_MODE_PUSH_TOWER_TOP] = "_top",
	[BOT_MODE_PUSH_TOWER_MID] = "_mid",
	[BOT_MODE_PUSH_TOWER_BOT] = "_bot",
}
-- May the bot finish its target under this tower (TowerDive.Allows)? Every stop below asks it before it turns the bot
-- away, so they agree with the pick-off and the laning hand-over (game 251, 12:06: three of them stopped one chase).
function Retreat.MayDive(tower, gate)
	return Fu.IsValidHero(botTarget) and Retreat.TowerDive.Allows(bot, botTarget, tower, gate) == true
end
local function TowerHoldCheck()
	local hold = bot._towerChaseHold
	if hold == nil then
		return 0
	end
	local now = DotaTime()
	-- A fight one of ours just opened and the bot is in (#228: open_fight.lua keeps the time on the handle) ends it
	-- too. Game 253 t=1734: Earthshaker slammed five at Radiant's mid T3 and Life Stealer, at full HP, was held out for
	-- 9 s.
	if now < (bot._openFightUntil or -math.huge) then
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-clear why=open-fight stop=%s tower=%s age=%.1f hp=%.2f",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(hold.why),
				tostring(hold.name),
				now - (hold.startTime or now),
				hpRatio
			)
		)
		bot._towerChaseHold = nil
		return 0
	end
	-- The hold keeps the bot off this tower for 9 s after a stop; a target there that is nearly dead now ends it.
	if bot:IsAlive() and Fu.IsValidHero(botTarget) then
		local targetTower = Retreat.TowerDive.TowerBy(botTarget)
		if
			targetTower ~= nil
			and targetTower:GetUnitName() == hold.name
			and Retreat.MayDive(targetTower, "tower-hold")
		then
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s tower-hold-clear why=dive stop=%s tower=%s age=%.1f hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					tostring(hold.why),
					tostring(hold.name),
					now - (hold.startTime or now),
					hpRatio
				)
			)
			bot._towerChaseHold = nil
			return 0
		end
	end
	local pushing = Fu.IsPushing(bot)
	local dist = GetUnitToLocationDistance(bot, hold.loc)
	-- The tower handle: valid = not null, seen and alive (not Fu.IsValidBuilding: that also fails on invulnerable,
	-- e.g. a glyph). A briefly invalid handle keeps the hold on the stored location (game 067, t=2515-2522: Nyx's hold
	-- on Radiant's mid T3 ended with no line, and she was stopped there again 7s in); DiveRules.TowerHoldEnd tells a
	-- tower that fell (null / dead) from one out of vision.
	local towerNull, towerSeen, towerAlive = true, false, false
	pcall(function()
		towerNull = hold.tower == nil or hold.tower:IsNull()
		if not towerNull then
			towerSeen = hold.tower:CanBeSeen() == true
			towerAlive = hold.tower:IsAlive() == true
		end
	end)
	if not towerNull and towerSeen and towerAlive then
		hold.invalidSince = nil
	else
		hold.invalidSince = hold.invalidSince or now
	end
	-- The clock stops while a push pauses the hold (DiveRules.TowerHoldPausedUntil; game 068, t=924-932, Clinkz).
	if hold.paused then
		hold.untilTime = DiveRules.TowerHoldPausedUntil(now, hold.remaining, hold.startTime)
	end
	-- Team finish (DiveRules.TeamFinish, decision D9 on #159): read on every check, in any mode and for any stop. The
	-- allies are counted round the tower, over the team slots (humans too), not round the bot: a latched bot runs to
	-- 1700+ and would lose the far allies from its own nearby list. Proximity, not each ally's attack target: that
	-- changes every swing (creep, tower, creep) and would bring the flipping back. The creeps are the bot's nearby lane
	-- creeps (radius 1600) inside the tower's range; a bot far from the tower may miss some, which only keeps the latch.
	-- An allied bot counts only in a push mode (DiveRules.FinishAllyCounts, game 107: a hero chase at the tower is no
	-- finish). Not read once the bot is dead (the clear line prints the last check's values).
	if bot:IsAlive() then
		local healthy = 0
		for slot = 1, 5 do
			local ally = GetTeamMember(slot)
			if
				ally ~= nil
				and ally ~= bot
				and Fu.IsValidHero(ally)
				and not ally:IsIllusion()
				and GetUnitToLocationDistance(ally, hold.loc) <= DiveRules.FINISH_RADIUS
				and Fu.GetHP(ally) >= DiveRules.FINISH_HEALTHY_HP
				and DiveRules.FinishAllyCounts(ally:IsBot(), Fu.IsPushing(ally))
			then
				healthy = healthy + 1
			end
		end
		local creeps = false
		for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
			if Fu.IsValid(creep) and GetUnitToLocationDistance(creep, hold.loc) <= hold.range then
				creeps = true
				break
			end
		end
		local botHealthy = Fu.GetHP(bot) >= DiveRules.FINISH_HEALTHY_HP
		local finishOn
		finishOn, hold.finishFullAt = DiveRules.TeamFinish(healthy, botHealthy, creeps, now, hold.finishFullAt)
		hold.finishHealthy, hold.finishCreeps = healthy, creeps
		if finishOn ~= (hold.finish == true) then
			hold.finish = finishOn or nil
			-- finishSeen (clear line): the finish was on at some check of this hold, so its runs= can pass 2.
			hold.finishSeen = hold.finishSeen or finishOn
			hold.finishChanges = (hold.finishChanges or 0) + 1
		end
		-- A line when the state differs from the last one printed for this hold, at most one per 2s: a change inside the
		-- 2s prints when they are over, if it still holds (changes=: the changes since the last line, 1 when none was
		-- skipped), so the lines of a hold alternate on=1 / on=0.
		if (hold.finish == true) ~= (hold.finishLogged == true) and now >= (hold.finishLogAt or -999) then
			hold.finishLogAt = now + 2
			hold.finishLogged = hold.finish
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s tower-hold-finish on=%d healthy=%d botHealthy=%d creeps=%d hp=%.2f tower=%s dist=%d latched=%d stop=%s mode=%d age=%.1f changes=%d",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					hold.finish and 1 or 0,
					healthy,
					botHealthy and 1 or 0,
					creeps and 1 or 0,
					Fu.GetHP(bot),
					tostring(hold.name),
					math.floor(dist),
					hold.latched and 1 or 0,
					tostring(hold.why),
					activeMode or -1,
					now - (hold.startTime or now),
					hold.finishChanges or 0
				)
			)
			hold.finishChanges = nil
		end
	end
	-- Every end of a hold says why (tower-hold-end why=siege has its own line below). age: seconds since the stop;
	-- lastDist / lastAgo: the bot's distance to the tower at the last check before (for why=death: where it died).
	local function logClear(why)
		hold.clearWhy = why
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-clear why=%s stop=%s tower=%s dist=%d left=%.1f hp=%.2f mode=%d age=%.1f stopMode=%d lastDist=%d lastAgo=%.1f null=%d vis=%d alive=%d latched=%d runs=%d finish=%d healthy=%d creeps=%d finishSeen=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				tostring(hold.why),
				tostring(hold.name),
				math.floor(dist),
				hold.untilTime - now,
				hpRatio,
				activeMode or -1,
				now - (hold.startTime or now),
				hold.stopMode or -1,
				math.floor(hold.lastDist or dist),
				now - (hold.lastAt or now),
				towerNull and 1 or 0,
				towerSeen and 1 or 0,
				towerAlive and 1 or 0,
				hold.latched and 1 or 0,
				hold.runs or 0,
				hold.finish and 1 or 0,
				hold.finishHealthy or 0,
				hold.finishCreeps and 1 or 0,
				hold.finishSeen and 1 or 0
			)
		)
	end
	local deathsNow = hold.deaths
	pcall(function()
		deathsNow = GetHeroDeaths(bot:GetPlayerID())
	end)
	local endWhy = DiveRules.TowerHoldEnd({
		died = not bot:IsAlive() or (hold.deaths ~= nil and deathsNow ~= nil and deathsNow > hold.deaths),
		invalidFor = hold.invalidSince ~= nil and now - hold.invalidSince or nil,
		fell = towerNull or not towerAlive,
		null = towerNull,
		seen = towerSeen,
		age = now - (hold.startTime or now),
		expired = now > hold.untilTime,
		-- The time alone doesn't end a hold with the bot still inside the zone (game 069: 5 did, see TowerHoldEnd).
		outOfZone = dist > hold.range + (hold.margin or DiveRules.HOLD_MARGIN) + DiveRules.HOLD_EXPIRE_OUT,
		insideZone = dist < hold.range + (hold.margin or DiveRules.HOLD_MARGIN) + DiveRules.HOLD_RELEASE,
	})
	if endWhy ~= nil then
		logClear(endWhy)
		bot._towerChaseHold = nil
		return 0
	end
	hold.lastDist, hold.lastAt = dist, now
	local towerValid = not towerNull and towerSeen and towerAlive
	-- Team siege of the hold tower (DiveRules.TowerHoldState): only read while pushing after a no-target stop.
	local pushLaneTower, alliesAtTower = false, 0
	if pushing and hold.why == "no-target" and towerValid then
		local suffix = PUSH_LANE_SUFFIX[bot:GetActiveMode()]
		pushLaneTower = suffix ~= nil and string.find(hold.tower:GetUnitName() or "", suffix, 1, true) ~= nil
		if pushLaneTower then
			for _, ally in pairs(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(ally)
					and ally ~= bot
					and not ally:IsIllusion()
					and GetUnitToUnitDistance(ally, hold.tower) <= 1200
				then
					alliesAtTower = alliesAtTower + 1
				end
			end
		end
	end
	-- A push pauses the hold, it doesn't end it (DiveRules.TowerHoldState; game 064, 12:24-12:31, Alchemist).
	-- The end is TowerHoldEnd's (above): a hold past its time with the bot still in the zone goes on here.
	-- A re-entry latches the hold (DiveRules.TowerHoldRun; game 087, Zeus at Radiant's bottom and mid T1), and a push
	-- doesn't pause a latched hold. While the team finish is on (above) the latch is off: a latched hold acts unlatched
	-- (the push pauses it again) and a re-entry doesn't latch; hold.latched is kept, so the latch is back once the
	-- finish ends.
	local holdLatched = hold.latched == true and not hold.finish
	local run, inside, entered = DiveRules.TowerHoldRun(dist, hold.range, hold.inside, hold.margin, holdLatched)
	local zone = hold.range + (hold.margin or DiveRules.HOLD_MARGIN)
	local state = DiveRules.TowerHoldState(
		now,
		math.max(hold.untilTime, now),
		true,
		pushing,
		hold.paused,
		pushLaneTower,
		alliesAtTower,
		hold.why,
		holdLatched
	)
	if state == "siege" then
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-end why=siege stop=%s tower=%s dist=%d allies=%d left=%.1f hp=%.2f mode=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				hold.why,
				hold.name,
				math.floor(GetUnitToLocationDistance(bot, hold.loc)),
				alliesAtTower,
				hold.untilTime - now,
				hpRatio,
				activeMode or -1
			)
		)
		hold.clearWhy = "siege"
		bot._towerChaseHold = nil
		return 0
	end
	if state == "expire" then
		logClear("expire")
		bot._towerChaseHold = nil
		return 0
	end
	-- tower-hold-pause / tower-hold-resume: a pause line at most every 2s (a push / attack flip would repeat it); every
	-- pause line that printed gets its resume line (or the clear line if the hold ends during the pause). Game 069: 19
	-- pauses, 6 resume lines - the resume printed only when the hold ran again, on a 2s clock of its own.
	local function logChange(what)
		if what == "pause" then
			if now < (bot._towerHoldChangeLogAt or -999) then
				return
			end
			bot._towerHoldChangeLogAt = now + 2
			hold.pauseLogged = true
		elseif not hold.pauseLogged then
			return
		else
			hold.pauseLogged = nil
		end
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-%s why=%s tower=%s dist=%d zone=%d left=%.1f hp=%.2f mode=%d age=%.1f inZone=%d depth=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				what,
				hold.why,
				hold.name,
				math.floor(dist),
				math.floor(zone),
				hold.untilTime - now,
				hpRatio,
				activeMode or -1,
				now - (hold.startTime or now),
				dist < zone and 1 or 0,
				math.floor(zone - dist)
			)
		)
	end
	if state == "pause" then
		-- "inside" (and a run in progress) stay as they were: a push that walks the bot in after a run and drops makes
		-- the resume a re-entry.
		if not hold.paused then
			hold.paused = true
			-- The time left now (at least 2s, once per hold) is what the hold gets back when the push ends
			-- (DiveRules.TowerHoldPauseLeft / TowerHoldPausedUntil).
			hold.remaining, hold.floored = DiveRules.TowerHoldPauseLeft(hold.untilTime - now, hold.floored)
			logChange("pause")
		end
		return 0
	end
	hold.paused = nil
	hold.inside = inside
	-- No latch while the team finish is on (decision D9).
	if entered and not hold.finish then
		hold.latched = true
	end
	-- The latched hold at the top desire while the bot is inside the zone and no team finish runs (#305 item 4,
	-- DiveRules.TowerHoldTop; GetDesireHelper's tag 250 returns it, Retreat.TowerChaseHoldRun prints tower-hold-top).
	hold.top = DiveRules.TowerHoldTop(hold.latched == true, hold.finish == true, dist, zone, hold.top) or nil
	-- tower-hold-latch (game 107 fix): one line per re-entry, on=1 when it latched the hold, on=0 why=finish when the
	-- team finish kept it unlatched (healthy= the allies counted: humans near, bots near and pushing).
	if entered then
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-latch on=%d why=%s stop=%s tower=%s dist=%d left=%.1f hp=%.2f mode=%d age=%.1f healthy=%d creeps=%d runs=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				(hold.latched and not hold.finish) and 1 or 0,
				hold.finish and "finish" or "reentry",
				tostring(hold.why),
				tostring(hold.name),
				math.floor(dist),
				hold.untilTime - now,
				hpRatio,
				activeMode or -1,
				now - (hold.startTime or now),
				hold.finishHealthy or 0,
				hold.finishCreeps and 1 or 0,
				hold.runs or 0
			)
		)
	end
	-- inZone / depth (zone minus dist): game 087, t=1030, Zeus resumed 18 inside the zone (882 of 900) after team
	-- roam took over from a dropped push.
	if state == "resume" then
		logChange("resume")
	end
	if not run then
		hold.running = nil
		return 0
	end
	-- One line at the start of each run stretch (the 3s tower-hold line below hides when a run starts): entry=first
	-- for the stop's own run, reentry when a mode walked the bot back into the zone (that latches the hold, unless the
	-- team finish is on).
	if not hold.running then
		hold.running = true
		hold.runs = (hold.runs or 0) + 1
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-run entry=%s latched=%d why=%s tower=%s dist=%d zone=%d left=%.1f hp=%.2f mode=%d age=%.1f finish=%d healthy=%d creeps=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				entered and "reentry" or "first",
				hold.latched and 1 or 0,
				hold.why,
				hold.name,
				math.floor(dist),
				math.floor(zone),
				hold.untilTime - now,
				hpRatio,
				activeMode or -1,
				now - (hold.startTime or now),
				hold.finish and 1 or 0,
				hold.finishHealthy or 0,
				hold.finishCreeps and 1 or 0
			)
		)
	end
	if now >= (bot._towerHoldLogAt or -999) then
		bot._towerHoldLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold why=%s tower=%s dist=%d zone=%d left=%.1f hp=%.2f mode=%d age=%.1f",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				hold.why,
				hold.name,
				math.floor(dist),
				math.floor(hold.range + (hold.margin or DiveRules.HOLD_MARGIN)),
				hold.untilTime - now,
				hpRatio,
				activeMode or -1,
				now - (hold.startTime or now)
			)
		)
	end
	return 0.5
end
-- Once per think: GetDesireHelper's early check and Retreat.ShouldRun both ask.
function Retreat.TowerChaseHoldRun()
	local now = DotaTime()
	if bot._towerHoldCheckAt == now then
		return bot._towerHoldCheckRun or 0
	end
	bot._towerHoldCheckAt = now
	local hold = bot._towerChaseHold
	local wasTop = hold ~= nil and hold.top == true
	bot._towerHoldCheckRun = TowerHoldCheck()
	-- A check that let the bot go (an end, a pause, no run) takes the top desire off too.
	if hold ~= nil and bot._towerHoldCheckRun <= 0 then
		hold.top = nil
	end
	if wasTop or hold ~= nil and hold.top == true then
		Retreat.TowerHoldTopTick(hold, wasTop, now)
	end
	return bot._towerHoldCheckRun
end
-- tower-hold-top (#305 item 4, DiveRules.TowerHoldTop): on=1 when a latched hold takes the top desire, on=0 when it
-- lets it go (why=out: past the zone + release; finish: a team finish turned on; end:<clear why>: the hold ended;
-- off: a check that did not run the bot). Change lines only, at most one on=1 per 2 s per bot; an on=0 prints only for
-- a printed on=1. mode / modeDesire: the mode that walked the bot in and its desire (game 314, Bloodseeker: attack at
-- 1.13); deeper: how much nearer the tower the bot got after the raise (the effect: about 0 when the hold wins at once);
-- minDist / range: its closest distance while raised and the tower's attack range. Runs only while a hold is raised:
-- one distance read per think.
function Retreat.TowerHoldTopTick(hold, wasTop, now)
	local on = bot._towerChaseHold == hold and hold.top == true
	local dist = math.floor(GetUnitToLocationDistance(bot, hold.loc))
	if on and not wasTop then
		hold.topSince, hold.topDist, hold.topMin, hold.topLogged = now, dist, dist, nil
		if now >= (bot._towerHoldTopLogAt or -999) then
			bot._towerHoldTopLogAt = now + 2
			hold.topLogged = true
			local modeDesire = -1
			pcall(function()
				modeDesire = bot:GetActiveModeDesire()
			end)
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s tower-hold-top on=1 desire=%.2f stop=%s tower=%s dist=%d zone=%d range=%d left=%.1f hp=%.2f mode=%d modeDesire=%.2f age=%.1f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					DiveRules.HOLD_TOP_DESIRE,
					tostring(hold.why),
					tostring(hold.name),
					dist,
					math.floor(hold.range + (hold.margin or DiveRules.HOLD_MARGIN)),
					math.floor(hold.range),
					hold.untilTime - now,
					Fu.GetHP(bot),
					bot:GetActiveMode() or -1,
					modeDesire or -1,
					now - (hold.startTime or now)
				)
			)
		end
		return
	end
	if on then
		hold.topMin = math.min(hold.topMin or dist, dist)
		return
	end
	if hold.topLogged then
		local why = "off"
		if bot._towerChaseHold ~= hold then
			why = "end:" .. tostring(hold.clearWhy or "other")
		elseif hold.finish then
			why = "finish"
		elseif hold.latched then
			why = "out"
		end
		local minDist = math.min(hold.topMin or dist, dist)
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-top on=0 why=%s tower=%s dist=%d held=%.1f deeper=%d minDist=%d range=%d hp=%.2f mode=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				tostring(hold.name),
				dist,
				now - (hold.topSince or now),
				math.max(0, (hold.topDist or dist) - minDist),
				minDist,
				math.floor(hold.range),
				Fu.GetHP(bot),
				bot:GetActiveMode() or -1
			)
		)
	end
	hold.topSince, hold.topDist, hold.topMin, hold.topLogged = nil, nil, nil, nil
end
-- After a stop: keep out of the tower's range + margin for HOLD_SECONDS (TowerHoldCheck).
local function StartTowerHold(tower, towerRange, margin, why)
	if bot._towerChaseHold ~= nil then
		-- A hold on another tower is replaced (the same tower never gets here, see the callers).
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-clear why=replaced stop=%s tower=%s new=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(bot._towerChaseHold.why),
				tostring(bot._towerChaseHold.name),
				tower:GetUnitName()
			)
		)
	end
	bot._towerChaseHold = {
		tower = tower,
		loc = tower:GetLocation(),
		name = tower:GetUnitName(),
		range = towerRange,
		margin = margin,
		untilTime = DotaTime() + DiveRules.HOLD_SECONDS,
		inside = true,
		why = why,
		-- For the clear line and DiveRules.TowerHoldPausedUntil / TowerHoldEnd: when, in which mode, and the bot's death
		-- count (a hold ends with the death).
		startTime = DotaTime(),
		stopMode = activeMode or -1,
		deaths = GetHeroDeaths(bot:GetPlayerID()),
	}
end
-- Enemy heroes seen in the last 5s farther than this from the T3 can't respond to a chase there.
local HG_RESPOND_RADIUS = 3500
-- The chase into the enemy high ground while their T3 stands (DiveRules.HighGroundChaseDecision; game 069, 22:48,
-- Alchemist and Axe). Before the T3's range, going on someone toward it, outside a push. Returns the run time or 0.
local function HighGroundChaseRun()
	if Fu.IsPushing(bot) or not Fu.IsGoingOnSomeone(bot) then
		return 0
	end
	local t3 = nil
	for _, tower in pairs(bot:GetNearbyTowers(700 + DiveRules.APPROACH_MARGIN, true) or {}) do
		-- Invulnerable counts (the T2 of its lane still stands): Fu.IsValidBuilding would skip it.
		local ok, standing = pcall(function()
			return not tower:IsNull() and tower:IsAlive() and string.find(tower:GetUnitName() or "", "tower3_", 1, true)
		end)
		if ok and standing then
			t3 = tower
			break
		end
	end
	if t3 == nil or bot._towerChaseHold ~= nil and bot._towerChaseHold.name == t3:GetUnitName() then
		return 0
	end
	local okRange, rawRange = pcall(function()
		return t3:GetAttackRange()
	end)
	local towerRange = (okRange and type(rawRange) == "number" and rawRange > 0) and rawRange or 700
	local towerDist = GetUnitToUnitDistance(bot, t3)
	if towerDist <= towerRange or towerDist > towerRange + DiveRules.APPROACH_MARGIN then
		return 0
	end
	local hasTarget = Fu.IsValidHero(botTarget)
		and Fu.CanBeAttacked(botTarget)
		and not Fu.IsSuspiciousIllusion(botTarget)
	local approaching = hasTarget and GetUnitToUnitDistance(botTarget, t3) < towerDist
		or GetUnitToLocationDistance(t3, bot:GetExtrapolatedLocation(0.5)) < towerDist - 50
	if not approaching then
		return 0
	end
	local t3Loc = t3:GetLocation()
	local responders, enemiesDead = 0, 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			local seenFar = seen ~= nil
				and seen.time_since_seen < 5.0
				and Fu.GetLocationToLocationDistance(seen.location, t3Loc) > HG_RESPOND_RADIUS
			if not seenFar then
				responders = responders + 1
			end
		else
			enemiesDead = enemiesDead + 1
		end
	end
	local chasers = 1
	for _, ally in pairs(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			chasers = chasers + 1
		end
	end
	-- The target dying first: our damage in 2s (about 2 tower shots) against its HP.
	local teamDamage, targetHealth = 0, 0
	if hasTarget then
		targetHealth = botTarget:GetHealth()
		teamDamage = bot:GetEstimatedDamageToTarget(true, botTarget, 2.0, DAMAGE_TYPE_ALL) or 0
		for _, ally in pairs(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
				teamDamage = teamDamage + (ally:GetEstimatedDamageToTarget(true, botTarget, 2.0, DAMAGE_TYPE_ALL) or 0)
			end
		end
	end
	local act, why = DiveRules.HighGroundChaseDecision({
		highGround = true,
		pushing = false,
		approaching = true,
		responders = responders,
		chasers = chasers,
		enemiesDead = enemiesDead,
		teamDamage = teamDamage,
		targetHealth = targetHealth,
	})
	if act ~= "leave" then
		return 0
	end
	StartTowerHold(t3, towerRange, DiveRules.APPROACH_MARGIN, why)
	if DotaTime() >= (bot._hgChaseLogAt or -999) then
		bot._hgChaseLogAt = DotaTime() + 2
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-approach-stop why=%s tower=%s target=%s responders=%d chasers=%d enemiesDead=%d dmg=%d targetHp=%d mode=%d hold=%d dist=%d hpr=%.2f",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				t3:GetUnitName(),
				hasTarget and (string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")) or "none",
				responders,
				chasers,
				enemiesDead,
				math.floor(teamDamage),
				math.floor(targetHealth),
				activeMode or -1,
				DiveRules.HOLD_SECONDS,
				math.floor(towerDist),
				hpRatio
			)
		)
	end
	return 2.88
end
local function TowerChaseRun()
	local holdRun = Retreat.TowerChaseHoldRun()
	if holdRun > 0 then
		return holdRun
	end
	-- In an opened fight (TowerHoldCheck) no tower stops the bot either.
	if DotaTime() < (bot._openFightUntil or -math.huge) then
		return 0
	end
	local highGroundRun = HighGroundChaseRun()
	if highGroundRun > 0 then
		return highGroundRun
	end
	-- Range + APPROACH_MARGIN (700 + 600) for the check before the edge (DiveRules.TowerApproachDecision).
	local tower = (bot:GetNearbyTowers(700 + DiveRules.APPROACH_MARGIN, true) or {})[1]
	if not Fu.IsValidBuilding(tower) then
		return 0
	end
	-- No new stop on a tower whose hold is still on (9s): the hold itself keeps the bot out (game 067, t=2522: Nyx was
	-- stopped again at Radiant's mid T3 7s into the hold, which restarted the 9s).
	if bot._towerChaseHold ~= nil and bot._towerChaseHold.name == tower:GetUnitName() then
		return 0
	end
	local okRange, rawRange = pcall(function()
		return tower:GetAttackRange()
	end)
	local towerRange = (okRange and type(rawRange) == "number" and rawRange > 0) and rawRange or 700
	local towerDist = GetUnitToUnitDistance(bot, tower)
	if towerDist > towerRange + DiveRules.APPROACH_MARGIN then
		return 0
	end
	local atEdge = towerDist <= towerRange + DiveRules.HOLD_MARGIN
	local towerOnBot = atEdge and (tower:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(1.5))
	local hasTarget = Fu.IsValidHero(botTarget)
		and Fu.CanBeAttacked(botTarget)
		and not Fu.IsSuspiciousIllusion(botTarget)
	-- Not shot yet, but chasing a hero who stands inside the tower's range, where the bot can't hit him from outside
	-- it: decide before walking in.
	local goingOn = Fu.IsGoingOnSomeone(bot)
	local entering = atEdge
		and not towerOnBot
		and hasTarget
		and goingOn
		and GetUnitToUnitDistance(botTarget, tower) <= towerRange
		and DiveRules.MustEnterTowerRange(
			GetUnitToUnitDistance(bot, tower),
			GetUnitToUnitDistance(botTarget, tower),
			bot:GetAttackRange(),
			towerRange
		)
	-- Before the edge (DiveRules.TowerApproachDecision): going on someone toward the tower, its target nearer the
	-- tower than it is, or moving toward the tower (0.5s ahead at least 50 closer).
	local approaching = not towerOnBot
		and not entering
		and goingOn
		and towerDist > towerRange
		and (
			hasTarget and GetUnitToUnitDistance(botTarget, tower) < towerDist
			or GetUnitToLocationDistance(tower, bot:GetExtrapolatedLocation(0.5)) < towerDist - 50
		)
	if not towerOnBot and not entering and not approaching then
		return 0
	end
	local okRate, rawRate = pcall(function()
		return tower:GetSecondsPerAttack()
	end)
	local shotEvery = (okRate and type(rawRate) == "number" and rawRate > 0) and rawRate or 1.0
	local window = Clamp(shotEvery * 2, 1.5, 3.0)
	local shotDamage = bot:GetActualIncomingDamage(tower:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL) or 0
	local teamDamage, targetHealth, backup = 0, 0, 0
	if hasTarget and not approaching then
		targetHealth = botTarget:GetHealth()
		-- The tower-dive gate's backup count (TowerDive.Backup): a kill with enemy backup near is no stay.
		backup = Retreat.TowerDive.Backup(bot, botTarget, botTarget:GetPlayerID())
		teamDamage = bot:GetEstimatedDamageToTarget(true, botTarget, window, DAMAGE_TYPE_ALL) or 0
		for _, ally in pairs(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
				teamDamage = teamDamage
					+ (ally:GetEstimatedDamageToTarget(true, botTarget, window, DAMAGE_TYPE_ALL) or 0)
			end
		end
	end
	-- The visible enemy heroes near: what they can do to the bot in the same window (the engine's estimate, the one
	-- teamDamage uses, spells that are ready included).
	local enemyDamage, enemyCount = 0, 0
	for _, enemyHero in pairs(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			enemyCount = enemyCount + 1
			enemyDamage = enemyDamage + (enemyHero:GetEstimatedDamageToTarget(true, bot, window, DAMAGE_TYPE_ALL) or 0)
		end
	end
	-- T1/T2 only (unit names npc_dota_<team>_tower1_mid ...): fights at a T3 or T4 are base fights, where running
	-- from the tower's target would leave the team short.
	local outerTower = string.find(tower:GetUnitName() or "", "tower[12]_") ~= nil
	local act, why
	if approaching then
		act, why = DiveRules.TowerApproachDecision({
			-- Before the edge: T2/T3 (all 9 game 065 deaths were at a T2; T1 fights stay with the edge rule).
			outerTower = string.find(tower:GetUnitName() or "", "tower[23]_") ~= nil,
			pushing = Fu.IsPushing(bot),
			approaching = true,
			botHealth = botHealth,
			shotDamage = shotDamage,
			enemyDamage = enemyDamage,
		})
	else
		act, why = DiveRules.TowerChaseDecision({
			towerOnBot = towerOnBot,
			entering = entering,
			outerTower = outerTower,
			pushing = Fu.IsPushing(bot),
			hasTarget = hasTarget,
			teamDamage = teamDamage,
			targetHealth = targetHealth,
			committed = hasTarget and IsCommittedKill(),
			botHealth = botHealth,
			shotDamage = shotDamage,
			enemyDamage = enemyDamage,
			backup = backup,
		})
	end
	if act == nil then
		return 0
	end
	-- "not-killable" is two tower shots' worth of damage (about 1.6 s): a nearly dead lone hero a healthy bot can finish
	-- in the next seconds is no reason to turn round (game 251 t=728).
	if act == "leave" and hasTarget and Retreat.MayDive(tower, "chase-stop") then
		return 0
	end
	if act == "leave" then
		-- A stop before the edge keeps the bot out of range + APPROACH_MARGIN, not only range + HOLD_MARGIN.
		StartTowerHold(tower, towerRange, approaching and DiveRules.APPROACH_MARGIN or DiveRules.HOLD_MARGIN, why)
	end
	-- On a change of decision (at most every 2s), else every 5s. Lines before the tower shoots have their own
	-- names (tower-entry-stop / tower-entry-go, tower-approach-stop before the edge), so the chase-stop / dive lines
	-- stay "the tower is on the bot".
	local logKey = act .. why .. tostring(entering) .. tostring(approaching)
	if
		DotaTime() >= (bot._towerChaseAnyAt or -999)
		and (logKey ~= bot._towerChaseLogKey or DotaTime() >= (bot._towerChaseLogAt or -999))
	then
		bot._towerChaseLogKey = logKey
		bot._towerChaseAnyAt = DotaTime() + 2
		bot._towerChaseLogAt = DotaTime() + 5
		local name
		-- The inside= / inMode= record, only when it is about this tower (GetDesireHelper keeps it every think).
		local insideSince = bot._towerInside
		if insideSince ~= nil and insideSince.name ~= tower:GetUnitName() then
			insideSince = nil
		end
		if approaching then
			name = "tower-approach-stop"
		elseif entering then
			name = act == "leave" and "tower-entry-stop" or "tower-entry-go"
		else
			name = act == "leave" and "chase-stop" or "dive"
		end
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s %s why=%s tower=%s target=%s hp=%d shot=%d every=%.2f range=%d dmg=%d targetHp=%d mode=%d enemyDmg=%d enemies=%d hold=%d dist=%d allies=%d hpr=%.2f inside=%.1f inMode=%d backup=%d",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				name,
				why,
				tower:GetUnitName(),
				hasTarget and (string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")) or "none",
				math.floor(botHealth),
				math.floor(shotDamage),
				shotEvery,
				math.floor(towerRange),
				math.floor(teamDamage),
				math.floor(targetHealth),
				activeMode or -1,
				math.floor(enemyDamage),
				enemyCount,
				act == "leave" and DiveRules.HOLD_SECONDS or 0,
				math.floor(towerDist),
				-- Allied heroes within 1200 (not the bot): reads whether a stop came with the fight on our side.
				math.max(0, #(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) - 1),
				hpRatio,
				-- Seconds inside the tower's range before this line (-1: not inside) and the mode it walked in with.
				insideSince ~= nil and DotaTime() - insideSince.since or -1,
				insideSince ~= nil and insideSince.mode or -1,
				-- Enemy heroes near the target or the bot (the tower-dive gate's count; 0 without a target).
				backup
			)
		)
	end
	if act ~= "leave" then
		return 0
	end
	-- Shot at or stopped before the edge: run the 2.88s out; entering: the hold walks it out of the zone from the next
	-- check.
	return entering and 0.5 or 2.88
end
function Retreat.ShouldRun()
	if bot:IsChanneling() or not bot:IsAlive() then
		return 0
	end
	if bot:HasModifier("modifier_medusa_stone_gaze_facing") then
		local attackTarget = bot:GetAttackTarget()
		if
			attackTarget ~= nil
			and attackTarget:GetUnitName() == "npc_dota_hero_medusa"
			and Fu.IsOtherAllyCanKillTarget(bot, attackTarget)
		then
		else
			return 3.33
		end
	end
	if
		(
			bot:GetCurrentMovementSpeed() > 330 and bot:DistanceFromFountain() < 10000
			or bot:DistanceFromFountain() < 5000
		) and not bot:WasRecentlyDamagedByAnyHero(5.0)
	then
		if botName == "npc_dota_hero_medusa" then
			local travelTime = bot:DistanceFromFountain() / bot:GetCurrentMovementSpeed()
			if mpRatio < 0.2 and mpRatio + manaRegen * travelTime / bot:GetMaxMana() < 0.4 then
				return travelTime
			end
		else
			local travelTime = bot:DistanceFromFountain() / bot:GetCurrentMovementSpeed()
			if hpRatio < 0.2 and hpRatio + healthRegen * travelTime / bot:GetMaxHealth() < 0.4 then
				return travelTime
			end
		end
	end
	for _, enemyHero in pairs(enemyHeroes) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local attackRange = enemyHero:GetAttackRange()
			if
				enemyHero:HasModifier("modifier_muerta_pierce_the_veil_buff")
				and Fu.IsInRange(bot, enemyHero, attackRange)
				and hpRatio < 0.5
			then
				local remainingTime = Fu.GetModifierTime(enemyHero, "modifier_muerta_pierce_the_veil_buff")
				if
					enemyHero:GetEstimatedDamageToTarget(false, bot, remainingTime, DAMAGE_TYPE_MAGICAL)
					>= botHealth + healthRegen * remainingTime
				then
					return remainingTime
				end
			elseif
				enemyHero:HasModifier("modifier_bristleback_active_conical_quill_spray")
				and Fu.IsInRange(bot, enemyHero, 400)
				and not enemyHero:IsFacingLocation(botLocation, 70)
			then
				return 3
			end
		end
	end
	if
		BOT_MODE_WISDOM_SHRINE
		and bot:GetActiveMode() == BOT_MODE_WISDOM_SHRINE
		and bot:GetActiveModeDesire() >= BOT_MODE_DESIRE_HIGH
	then
		local enemyTower = nil
		if GetTeam() == TEAM_RADIANT then
			enemyTower = GetTower(TEAM_DIRE, TOWER_BOT_1)
		else
			enemyTower = GetTower(TEAM_RADIANT, TOWER_TOP_1)
		end
		if enemyTower ~= nil and enemyTower:IsAlive() and GetUnitToUnitDistance(bot, enemyTower) < 1600 then
			local allyCount = Fu.GetAllyCount(bot, 1600)
			if Fu.IsInLaningPhase() or allyCount < 3 then
				return 2
			end
		end
	end
	local enemyFountainDistance = Fu.GetDistanceFromEnemyFountain(bot)
	if enemyFountainDistance < 1560 then
		return 2
	end
	if DotaTime() > 0 and Fu.IsEarlyGame() then
		local assignedLane = bot:GetAssignedLane()
		local team = GetTeam()
		local isDeepInEnemyLane = assignedLane == LANE_TOP
				and enemyFountainDistance < (team == TEAM_RADIANT and 12000 or 9000)
			or assignedLane == LANE_MID and enemyFountainDistance < (team == TEAM_RADIANT and 9000 or 8000)
			or assignedLane == LANE_BOT and enemyFountainDistance < (team == TEAM_RADIANT and 8700 or 11500)
		local nearbyEnemyTowers = bot:GetNearbyTowers(950, true)
		local diveTower = nearbyEnemyTowers[1]
		local isDivingTower = Fu.IsValidBuilding(diveTower)
			and GetUnitToUnitDistance(bot, diveTower) < (diveTower:GetAttackRange() or 700) + 200
		-- #12, game 087 0:26-0:31: a T2 is invulnerable while its T1 stands, so Fu.IsValidBuilding skipped it and the
		-- tier-2 rule below never ran before the T1 fell (no `anti-dive why=tower-tier2` line in games 086 / 087).
		-- The deep tower is read by its id instead (bots/lib/systems/deep_tower.lua), with the same reach.
		if not isDivingTower and Fu.IsValidHero(botTarget) then
			local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
			diveTower = DeepTower.InReach(bot:GetLocation())
			isDivingTower = diveTower ~= nil
		end
		-- Game 044, 6:00: this ran Kez (87% HP, 2 allies to 1) off a Puck at 16% HP next to Dire's T1: "deep in the
		-- lane" alone triggered it, and "two right-clicks" ignored his spells and his allies. Now only inside the
		-- enemy tower's reach, and not when the target dies to what we and the allies near can do in ~3s, or is
		-- under 25% HP while the tower is busy with someone else.
		if
			isDivingTower
			and Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			local teamDamage = bot:GetEstimatedDamageToTarget(true, botTarget, 3.0, DAMAGE_TYPE_ALL) or 0
			for _, ally in pairs(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
					teamDamage = teamDamage
						+ (ally:GetEstimatedDamageToTarget(true, botTarget, 3.0, DAMAGE_TYPE_ALL) or 0)
				end
			end
			local tower = diveTower
			local towerOnUs = tower:GetAttackTarget() == bot
			local killable = teamDamage >= botTarget:GetHealth()
			local lowTarget = Fu.GetHP(botTarget) < 0.25 and not towerOnUs
			-- #12, game 084 1:21-1:34 (maintainer: "just dont dive t2 early game, the damage is too big"): the
			-- killable / low-target exceptions hold for a tier-1 tower only (bots/lib/systems/tempo_rules.lua).
			local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
			local towerTier = TempoRules.TowerTier(tower:GetUnitName())
			if not TempoRules.EarlyDiveAllowed(towerTier, killable, lowTarget) and (killable or lowTarget) then
				if DotaTime() >= (bot._antiDiveLogAt or -999) then
					bot._antiDiveLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-RETREAT] t=%.0f %s anti-dive why=tower-tier2 tier=%d target=%s hp=%.2f killable=%s low=%s towerOnUs=%s",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							towerTier or 0,
							(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
							Fu.GetHP(botTarget),
							tostring(killable),
							tostring(lowTarget),
							tostring(towerOnUs)
						)
					)
				end
				return 2.88
			end
			if not killable and not lowTarget and not Retreat.MayDive(tower, "anti-dive") then
				if DotaTime() >= (bot._antiDiveLogAt or -999) then
					bot._antiDiveLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-RETREAT] t=%.0f %s anti-dive why=tower target=%s hp=%.2f dmg3s=%d targetHp=%d towerOnUs=%s",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
							Fu.GetHP(botTarget),
							math.floor(teamDamage),
							botTarget:GetHealth(),
							tostring(towerOnUs)
						)
					)
				end
				return 2.88
			end
		elseif isDeepInEnemyLane and Fu.IsValidHero(botTarget) and DotaTime() >= (bot._deepLaneLogAt or -999) then
			bot._deepLaneLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s anti-dive skipped why=deep-lane-only target=%s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", ""))
				)
			)
		end
	elseif DotaTime() > 0 then
		local chaseRun = TowerChaseRun()
		if chaseRun > 0 then
			return chaseRun
		end
	end
	local nearbyEnemyTowers = bot:GetNearbyTowers(900, true)
	local nearbyEnemyBarracks = bot:GetNearbyBarracks(900, true)
	local aliveEnemies = Fu.GetNumOfAliveHeroes(true)
	local enemyAncientDistance = GetUnitToUnitDistance(bot, enemyAncient)
	local isCommitted = IsCommittedKill()
	if #nearbyEnemyBarracks >= 1 and aliveEnemies >= 2 and not isCommitted then
		if #nearbyEnemyTowers >= 2 or enemyAncientDistance <= 1314 or enemyFountainDistance <= 2828 then
			return 2
		end
	end
	if (enemyAncientDistance <= 2000 or enemyFountainDistance <= 3000) and not isCommitted then
		local nearbyAllyCreeps = bot:GetNearbyLaneCreeps(900, false)
		-- Only our creeps level with the bot or ahead of it count (#71, lane_cover_count.lua): creeps behind it do not
		-- take the tower's shots.
		local towerHitWithoutCreeps = bot:WasRecentlyDamagedByTower(3.0)
			and require(GetScriptDirectory() .. "/lib/systems/lane_cover_count").Count(bot, nearbyAllyCreeps) < 2
		if towerHitWithoutCreeps or hpRatio < 0.9 then
			local canLastHitTarget = false
			if
				Fu.IsValidHero(botTarget)
				and Fu.CanBeAttacked(botTarget)
				and Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 150)
				and Fu.CanKillTarget(botTarget, bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
			then
				canLastHitTarget = true
			end
			if not canLastHitTarget then
				return 4
			end
		end
	end
	return 0
end
function Retreat.IsOnBot(unit)
	return Fu.IsChasingTarget(unit, bot) or unit:GetAttackTarget() == bot
end
function Retreat.GetUnitDesire(radius)
	-- #486: each branch below weighs all units of one name together, so a second unit of that name gives the same
	-- answer. A name is weighed once, and only the units whose rule reads it are asked whom they chase.
	local weighed = {}
	local enemyUnits = GetUnitList(UNIT_LIST_ENEMIES)
	for _, unit in pairs(enemyUnits) do
		if
			Fu.IsValid(unit)
			and not unit:IsBuilding()
			and Fu.IsInRange(bot, unit, radius)
			and not weighed[unit:GetUnitName()]
		then
			local unitName = unit:GetUnitName()
			local totalDamage = 0
			-- Only a real illusion. The suspicion check alone matched real heroes (Razor, Chaos Knight).
			if
				not unit:HasModifier("modifier_arc_warden_tempest_double")
				and Fu.IsSuspiciousIllusion(unit)
				and unit:IsIllusion()
			then
				-- Only illusions attacking or chasing this hero. Counting every illusion within 1600
				-- sent full-HP heroes into retreat near a Phantom Lancer army (game 016: 55 of these
				-- at 100% HP, Disruptor at 61:30-62:15).
				weighed[unitName] = true
				local illusions = Fu.GetSameUnitType(bot, 1600, unitName, true)
				totalDamage = Fu.GetUnitListTotalAttackDamage(bot, illusions, 5.0)
				local netDamage = bot:GetActualIncomingDamage(totalDamage, DAMAGE_TYPE_PHYSICAL) - healthRegen * 5.0
				if netDamage / botHealth > 0.5 then
					if netDamage / botHealth > 0.65 then
						bot._unitRunBy = unitName
						return 0.9
					else
						bot._unitRunBy = unitName
						return 0.75
					end
				end
			elseif string.find(unitName, "warlock_golem") and Retreat.IsOnBot(unit) then
				weighed[unitName] = true
				local golems = Fu.GetSameUnitType(bot, 1600, unitName, false)
				totalDamage = Fu.GetUnitListTotalAttackDamage(bot, golems, 5.0)
				local netDamage = bot:GetActualIncomingDamage(totalDamage, DAMAGE_TYPE_PHYSICAL) - healthRegen * 5.0
				if netDamage / botHealth > 0.45 then
					bot._unitRunBy = unitName
					return 0.9
				end
			elseif
				string.find(unitName, "broodmother_spider")
				and Retreat.IsOnBot(unit)
				and not Fu.IsInTeamFight(bot, 1600)
			then
				-- npc_dota_broodmother_spiderling / _spiderite. "spiderlings" (plural) never matched.
				weighed[unitName] = true
				local spiders = Fu.GetSameUnitType(bot, 1600, unitName, true)
				totalDamage = Fu.GetUnitListTotalAttackDamage(bot, spiders, 5.0)
				local netDamage = bot:GetActualIncomingDamage(totalDamage, DAMAGE_TYPE_PHYSICAL) - healthRegen * 5.0
				if netDamage / botHealth > 0.25 then
					bot._unitRunBy = unitName
					return 0.75
				end
			elseif string.find(unitName, "eidolon") and Retreat.IsOnBot(unit) and not Fu.IsInTeamFight(bot, 1600) then
				weighed[unitName] = true
				local eidolons = Fu.GetSameUnitType(bot, 1600, unitName, true)
				totalDamage = Fu.GetUnitListTotalAttackDamage(bot, eidolons, 5.0)
				local netDamage = bot:GetActualIncomingDamage(totalDamage, DAMAGE_TYPE_PHYSICAL) - healthRegen * 5.0
				if netDamage / botHealth > 0.25 then
					bot._unitRunBy = unitName
					return 0.9
				end
			end
		end
	end
	return 0
end
function Retreat.RetreatWhenTowerTargetedDesire()
	if DotaTime() > 10 * 60 or Fu.IsInTeamFight(bot, 1600) then
		return 0
	end
	local nearbyEnemyTowers = bot:GetNearbyTowers(900, true)
	if
		Fu.IsValidBuilding(nearbyEnemyTowers[1])
		and not Fu.IsPushing(bot)
		and not Retreat.MayDive(nearbyEnemyTowers[1], "tower-target")
	then
		local towerReach = (nearbyEnemyTowers[1]:GetAttackRange() or 700) + 160
		local underTower = GetUnitToUnitDistance(bot, nearbyEnemyTowers[1]) < towerReach
		if nearbyEnemyTowers[1]:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(1.5) then
			return BOT_MODE_DESIRE_ABSOLUTE
		end
		if
			underTower and (Fu.IsGoingOnSomeone(bot) or activeMode == BOT_MODE_ATTACK or activeMode == BOT_MODE_RUNE)
		then
			if
				Fu.IsValidHero(botTarget)
				and not Fu.IsSuspiciousIllusion(botTarget)
				and not botTarget:HasModifier("modifier_dazzle_shallow_grave")
				and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			then
				-- Early game: never trade under T1 unless the kill is free.
				if Fu.IsEarlyGame() or Fu.IsInLaningPhase() then
					if not Fu.CanKillTarget(botTarget, bot:GetAttackDamage() * 1.8, DAMAGE_TYPE_PHYSICAL) then
						return BOT_MODE_DESIRE_VERYHIGH
					end
				end
				local estimatedDamage = bot:GetEstimatedDamageToTarget(true, botTarget, 5.0, DAMAGE_TYPE_ALL) * 1.2
				estimatedDamage = botTarget:GetActualIncomingDamage(estimatedDamage, DAMAGE_TYPE_ALL)
				if estimatedDamage / math.max(botTarget:GetHealth(), 1) < 0.88 then
					return 0.9
				end
			else
				return BOT_MODE_DESIRE_HIGH
			end
		end
	end
	return 0
end
function Retreat.ConsiderCompleteItem()
	local teamFightLocation = Fu.GetTeamFightLocation(bot)
	if
		teamFightLocation == nil
		and #enemyHeroes == 0
		and bot:DistanceFromFountain() < 4400
		and not bot:HasModifier("modifier_fountain_aura_buff")
	then
		if Fu.Item.GetEmptyInventoryAmount(bot) == 0 then
			local hasRecipe = false
			local recipeName = ""
			for slot = 9, 14 do
				local item = bot:GetItemInSlot(slot)
				if item then
					if string.find(item:GetName(), "item_recipe") then
						recipeName = item:GetName()
						hasRecipe = true
						break
					end
				end
			end
			if hasRecipe then
				local itemName = string.gsub(recipeName, "_recipe", "")
				local components = GetItemComponents(itemName)[1]
				local componentCount = 0
				for slot = 0, 14 do
					local item = bot:GetItemInSlot(slot)
					if item and not item:IsCombineLocked() then
						local slotItemName = item:GetName()
						if slot <= 8 and string.find(slotItemName, "recipe") then
							return 0
						end
						for i = 1, #components do
							if slotItemName == components[i] then
								componentCount = componentCount + 1
							end
						end
					end
				end
				if componentCount > 0 and componentCount == #components then
					return BOT_DESIRE_OVERRIDE * 1.5
				end
			end
		end
	end
	return 0
end
-- Weaver's escape Shukuchi (#161, bots/heroes/hero_weaver.lua sets _shukuchiEscape): while the invisibility lasts,
-- retreat sits above every other mode (team roam reads up to 1.50 in game 063) so no mode orders an attack, and the
-- rooted fight-back and the low-HP creep rules (which can hand her to attack mode) do not run. Game 063: 7 of 9
-- escapes ended 1-2s after the cast.
do
	local baseGetDesire = GetDesire
	GetDesire = function(...)
		if bot._shukuchiEscape ~= nil and bot:IsAlive() and bot:HasModifier("modifier_weaver_shukuchi") then
			return BOT_DESIRE_OVERRIDE * 2
		end
		return baseGetDesire(...)
	end
end
-- Retreat is held only below 60% HP. Game 030: held at any HP it kept healthy bots running 2s after
-- the danger was gone. Game 031, 1:20-1:37: without it Earthshaker (30-57% HP, no enemy near)
-- flipped retreat 0.70 / laning 0.30 27 times and stood in place.
GetDesire = require(GetScriptDirectory() .. "/lib/systems/mode_hold").Wrap(
	GetDesire,
	"retreat",
	BOT_MODE_RETREAT,
	function(bot)
		-- Not while rooted: the rooted fight-back in GetDesire drops retreat on purpose.
		return bot:GetHealth() < 0.6 * bot:GetMaxHealth() and not bot:IsRooted()
	end
)
-- #325 / #305: one enemy hero on us: leave when we lose the duel, and keep a dropped retreat 2s while still hit
-- (bots/lib/systems/duel_rules.lua).
GetDesire = require(GetScriptDirectory() .. "/lib/systems/duel_rules").WrapRetreat(GetDesire)
if SafeCall then
	local originalGetDesire = GetDesire
	if originalGetDesire then
		GetDesire = SafeCall(originalGetDesire, 0, "RETREAT_GetDesire")
	end
end
-- #410: Huskar stays or leaves on absolute HP (bots/lib/systems/huskar_rules.lua), outside the holds above: a leave
-- is 0.98, and in a stand / trade / kill the percentage rules (over-evasive, creep-low, the fountain line, the HP
-- formula, a held desire) give no retreat; the hard retreat is overruled only by a stand or a kill (game 128).
-- [SHy-HUSKAR] fight-read, [SHy-RETREAT] rule-skip.
GetDesire = require(GetScriptDirectory() .. "/lib/systems/huskar_fight").WrapRetreat(GetDesire)
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("retreat.GetDesire", GetDesire)
	Think = Perf.Wrap("retreat.Think", Think)
end
-- Retreat's final desire (after the hold) for team roam's special-unit cap (#165): a special unit never goes above
-- retreat while the enemy outnumbers us.
do
	local retreatGetDesire = GetDesire
	GetDesire = function(...)
		local desire = retreatGetDesire(...)
		-- #510: standing still under Rupture / in an active minefield (bots/lib/systems/hold_still.lua). Valve's retreat
		-- Think (this file has none) would walk the bot home and no guard reaches it, so retreat steps aside meanwhile.
		local holdStill = bot._holdStill
		if
			type(desire) == "number"
			and desire > 0
			and holdStill ~= nil
			and holdStill.untilAt ~= nil
			and DotaTime() < holdStill.untilAt
		then
			desire = BOT_MODE_DESIRE_NONE
		end
		if type(desire) == "number" then
			local last = bot._retreatFinalDesire
			if last == nil then
				last = {}
				bot._retreatFinalDesire = last
			end
			last.d, last.t = desire, DotaTime()
		end
		-- #375: retreating when a grave / False Promise lands decides the TP home under it (Fu.NoteSaveLanding).
		pcall(Fu.NoteSaveLanding, bot, desire)
		return desire
	end
end
return Retreat
