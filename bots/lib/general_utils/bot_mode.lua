-- Shared helper: bot mode.
local function installBotMode(Fu)
	function Fu.IsInTeamFight(unit, radius)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if radius == nil or radius > 1600 then
			radius = 1600
		end
		if unit._tfCache and DotaTime() - unit._tfCache[1] <= 0.2 then
			return unit._tfCache[2]
		end
		local attackingAllies = Fu.GetNearbyHeroes(unit, radius, false, BOT_MODE_ATTACK)
		local isInFight = #attackingAllies >= 2
		unit._tfCache = { DotaTime(), isInFight }
		return isInFight
	end
	function Fu.IsRetreating(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		local modeDesire = unit:GetActiveModeDesire()
		local recentlyDamaged = unit:WasRecentlyDamagedByAnyHero(2.0)
		return mode == BOT_MODE_RETREAT and modeDesire > BOT_MODE_DESIRE_MODERATE and unit:DistanceFromFountain() > 0
			or mode == BOT_MODE_EVASIVE_MANEUVERS and recentlyDamaged
			or unit:HasModifier("modifier_bloodseeker_rupture") and recentlyDamaged
			or mode == BOT_MODE_FARM and modeDesire > BOT_MODE_DESIRE_ABSOLUTE
	end
	function Fu.IsGoingOnSomeone(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		-- A defender that covers an ally from its waiting spot (hold_cover.lua, #294) goes on that enemy hero too.
		local cover = unit._holdCover
		-- A pushing bot on a chase (bots/lib/systems/push_dive.lua ChaseThink, game 314 decision) goes on its target too,
		-- so the hero's own chase spells run while the push mode stays.
		local chase = unit._pushChase
		return mode == BOT_MODE_ROAM
			or mode == BOT_MODE_TEAM_ROAM
			or mode == BOT_MODE_ATTACK
			or mode == BOT_MODE_DEFEND_ALLY
			or cover ~= nil and DotaTime() < cover.untilAt and Fu.IsDefending(unit)
			or chase ~= nil and DotaTime() < (chase.untilAt or -1) and Fu.IsPushing(unit)
	end
	function Fu.IsDefending(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		return mode == BOT_MODE_DEFEND_TOWER_TOP
			or mode == BOT_MODE_DEFEND_TOWER_MID
			or mode == BOT_MODE_DEFEND_TOWER_BOT
	end
	function Fu.IsPushing(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		return mode == BOT_MODE_PUSH_TOWER_TOP or mode == BOT_MODE_PUSH_TOWER_MID or mode == BOT_MODE_PUSH_TOWER_BOT
	end
	-- The lane of a push or defend mode (LANE_TOP / LANE_MID / LANE_BOT), nil for any other mode. Global
	-- movement while pushing or defending goes to this lane, not to GetAssignedLane() (game 062, 41:09:
	-- Nature's Prophet in push mid teleported to his assigned top lane).
	function Fu.GetModeLane(mode)
		if mode == BOT_MODE_PUSH_TOWER_TOP or mode == BOT_MODE_DEFEND_TOWER_TOP then
			return LANE_TOP
		end
		if mode == BOT_MODE_PUSH_TOWER_MID or mode == BOT_MODE_DEFEND_TOWER_MID then
			return LANE_MID
		end
		if mode == BOT_MODE_PUSH_TOWER_BOT or mode == BOT_MODE_DEFEND_TOWER_BOT then
			return LANE_BOT
		end
		return nil
	end
	function Fu.IsLaning(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		return mode == BOT_MODE_LANING
	end
	function Fu.IsDoingRoshan(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return unit:GetActiveMode() == BOT_MODE_ROSHAN
	end
	-- The "is attacking" gate of the hero files' Roshan spell rules (#591): attacking (Fu.IsAttacking), or stepped out of
	-- Roshan's hits in a take (a rotate or step-out stamp) with Roshan in sight. A ranged hero standing out of his reach
	-- casts its Roshan spells instead of nothing (live game on bebd18b, 37:22-37:45: Techies out for 20s, no cast).
	function Fu.IsSteppedOutOfRoshan(unit)
		if not Fu.IsUnitValid(unit) or unit:GetActiveMode() ~= BOT_MODE_ROSHAN then
			return false
		end
		local now = DotaTime()
		-- A support #518 holds back from the pit against a big area spell (`_roshHoldbackUntil`, kind=roshan) counts
		-- too: it casts at Roshan from where it stands, without walking in (maintainer, 2026-12-27, game 257 t=2248:
		-- Techies held ~950 from Roshan for 27 s casting nothing).
		if
			now >= (unit._roshRotateUntil or -999)
			and now >= (unit._roshStepOutUntil or -999)
			and now >= (unit._roshHoldbackUntil or -999)
		then
			return false
		end
		local roshanHandle = Fu.Utils.GameStates and Fu.Utils.GameStates.roshHandle
		return Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive() and roshanHandle:CanBeSeen()
	end
	function Fu.IsHittingRoshan(unit)
		return Fu.IsAttacking(unit) or Fu.IsSteppedOutOfRoshan(unit)
	end
	-- Leave the pit when this hero is low and Roshan is still healthy. Stay out until
	-- 60% HP so they do not step back in on the next heal tick. Huskar wants to be low.
	function Fu.ShouldLeaveRoshanFight(unit)
		if not Fu.IsUnitValid(unit) or not unit:IsAlive() then
			return false
		end
		if unit:GetUnitName() == "npc_dota_hero_huskar" then
			return false
		end
		-- Take turns tanking (#591, roshan_rotate.lua): a stepped-out hitter goes back when Roshan hits a healthy ally,
		-- and the whole team leaves when nobody in the take is healthy (also under 50% Roshan HP). First, so it runs
		-- before the step-out hold that reads the stamps it ends.
		if require(GetScriptDirectory() .. "/lib/systems/roshan_rotate").TakeTurns(Fu, unit) then
			return true
		end
		local hpRatio = Fu.GetHP(unit)
		local roshanHandle = Fu.Utils.GameStates and Fu.Utils.GameStates.roshHandle
		local roshanHpRatio = 1
		if Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive() and roshanHandle:CanBeSeen() then
			roshanHpRatio = Fu.GetHP(roshanHandle)
		else
			-- Out of sight (the hero stepped out of the pit): his HP as the team last saw it within 10s (the Roshan
			-- mode's RoshanHpSeen keeps it). It read 1 here, so a hero who stepped out at 19-34% Roshan HP was sent out
			-- of the fight as if Roshan were full (#12, game 088: t=1348 Lion, t=1725 Winter Wyvern `rosh-leave why=fight`).
			local seenHp = Fu.Utils.GameStates and Fu.Utils.GameStates.roshSeenHp
			local seen = seenHp and seenHp[unit:GetTeam()]
			if seen ~= nil and DotaTime() - (seen.at or -999) <= 10 and Fu.IsRoshanAlive() then
				roshanHpRatio = seen.ratio or 1
			end
		end
		unit._roshLeaveRoshHp = roshanHpRatio
		if roshanHpRatio <= 0.5 then
			unit._roshHoldOut = false
			return false
		end
		-- A hurt hitter rotates out of Roshan's hits and stays in a short take with no enemy hero near, instead of
		-- leaving it (#404, game 132: Muerta, Techies and Lina left at ~40% HP with Roshan at 82-57%, and Dire took
		-- the Aegis). Logs [SHy-ROSH] rosh-rotate / rosh-leave ttk= foes=.
		local RoshanRotate = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate")
		if RoshanRotate.Stay(Fu, unit, hpRatio, roshanHpRatio, roshanHandle) then
			unit._roshHoldOut = false
			return false
		end
		if hpRatio < 0.45 then
			if not unit._roshHoldOut and log then
				log(
					string.format(
						"[ROSH] %s leave hp=%.2f rosh=%.2f",
						string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""),
						hpRatio,
						roshanHpRatio
					)
				)
			end
			unit._roshHoldOut = true
		end
		if unit._roshHoldOut and hpRatio < 0.6 then
			return true
		end
		unit._roshHoldOut = false
		return false
	end
	function Fu.IsFarming(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		local target = Fu.GetProperTarget(unit)
		return mode == BOT_MODE_FARM
			or target ~= nil and target:IsAlive() and target:GetTeam() == TEAM_NEUTRAL and not Fu.IsRoshan(target)
	end
	function Fu.IsTeamActivityCount(unit, count)
		local teamPlayers = GetTeamPlayers(GetTeam())
		for i = 1, #teamPlayers do
			local member = GetTeamMember(i)
			if member ~= nil and member:IsAlive() then
				if Fu.GetAllyCount(member, 1600) >= count then
					return true
				end
			end
		end
		return false
	end
	function Fu.GetSpecialModeAllies(unit, range, targetMode)
		if not Fu.IsUnitValid(unit) then
			return {}
		end
		local allies = {}
		local teamPlayers = GetTeamPlayers(GetTeam())
		for i = 1, #teamPlayers do
			local member = GetTeamMember(i)
			if member ~= nil and member:IsAlive() then
				if member:GetActiveMode() == targetMode and GetUnitToUnitDistance(member, unit) <= range then
					table.insert(allies, member)
				end
			end
		end
		return allies
	end
	function Fu.GetSpecialModeAlliesCount(targetMode)
		local allies = Fu.GetSpecialModeAllies(GetBot(), 99999, targetMode)
		return #allies
	end
	function Fu.GetTeamFightLocation(unit)
		if not Fu.IsUnitValid(unit) then
			return nil
		end
		local fightLocation = nil
		local teamPlayers = GetTeamPlayers(GetTeam())
		for i = 1, #teamPlayers do
			local member = GetTeamMember(i)
			if
				member ~= nil
				and member:IsAlive()
				and Fu.IsInTeamFight(member, 1500)
				and Fu.GetEnemyCount(member, 1400) >= 2
			then
				local allies = Fu.GetSpecialModeAllies(member, 1400, BOT_MODE_ATTACK)
				-- No ally in the attack mode near the fight: Fu.GetCenterOfUnits({}) is Vector(0,0), the map
				-- centre, which sent TPs and the fight-lost count to a fight nobody is in (game 106:
				-- `[SHy-TP] tp-fight-go allies=0 enemies=0 fight=0,0`). Then the fight is where this member is.
				fightLocation = #allies > 0 and Fu.GetCenterOfUnits(allies) or member:GetLocation()
				break
			end
		end
		return fightLocation
	end
	function Fu.GetTeamFightAlliesCount(unit)
		if not Fu.IsUnitValid(unit) then
			return 0
		end
		local teamPlayers = GetTeamPlayers(GetTeam())
		local alliesCount = 0
		for i = 1, #teamPlayers do
			local member = GetTeamMember(i)
			if
				member ~= nil
				and member:IsAlive()
				and Fu.IsInTeamFight(member, 1200)
				and Fu.GetEnemyCount(member, 1400) >= 2
			then
				alliesCount = Fu.GetSpecialModeAlliesCount(BOT_MODE_ATTACK)
				break
			end
		end
		return alliesCount
	end
	function Fu.IsDoingTormentor(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local mode = unit:GetActiveMode()
		return mode == BOT_MODE_SIDE_SHOP or mode == BOT_MODE_WATCHER
	end
	function Fu.IsAnyAllyDefending(unit, lane)
		for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
			if Fu.IsValidHero(allyHero) and Fu.IsNotSelf(unit, allyHero) then
				local mode = allyHero:GetActiveMode()
				if
					mode == BOT_MODE_DEFEND_TOWER_TOP and lane == LANE_TOP
					or mode == BOT_MODE_DEFEND_TOWER_MID and lane == LANE_MID
					or mode == BOT_MODE_DEFEND_TOWER_BOT and lane == LANE_BOT
				then
					return true
				end
			end
		end
		return false
	end
end
return installBotMode
