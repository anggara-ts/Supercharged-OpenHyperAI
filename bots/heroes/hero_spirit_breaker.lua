-- Spirit Breaker: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local ChargeRules = require(GetScriptDirectory() .. "/lib/systems/charge_rules")
local BulldozeRules = require(GetScriptDirectory() .. "/lib/systems/bulldoze_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } }
local tAllAbilityBuildList = { { 3, 1, 2, 3, 3, 6, 3, 1, 1, 1, 6, 2, 2, 2, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
local sUtilityList = { "item_pipe", "item_lotus_orb", "item_crimson_guard", "item_heavens_halberd" }
local sUtility = sUtilityList[RandomInt(1, #sUtilityList)]
-- Stratz 7.42, week of 19 Nov 2026: pos 3, 42,617 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_branches",
	"item_gauntlets",
	"item_quelling_blade",
	"item_circlet",
	"item_bracer",
	"item_magic_wand",
	"item_phase_boots",
	"item_invis_sword",
	"item_yasha_and_kaya",
	"item_ultimate_scepter",
	"item_silver_edge",
	"item_ultimate_scepter_2",
	"item_blade_mail",
	"item_ancient_janggo",
	"item_wind_waker",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 1, 1,174 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_branches",
	"item_quelling_blade",
	"item_gauntlets",
	"item_circlet",
	"item_magic_wand",
	"item_bracer",
	"item_phase_boots",
	"item_invis_sword",
	"item_ultimate_scepter",
	"item_silver_edge",
	"item_black_king_bar",
	"item_ultimate_scepter_2",
	"item_echo_sabre",
	"item_heart",
	"item_sange_and_yasha",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 2, 11,575 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_quelling_blade",
	"item_gauntlets",
	"item_circlet",
	"item_bracer",
	"item_magic_wand",
	"item_phase_boots",
	"item_invis_sword",
	"item_yasha_and_kaya",
	"item_ultimate_scepter",
	"item_silver_edge",
	"item_wind_waker",
	"item_ultimate_scepter_2",
	"item_octarine_core",
	"item_blade_mail",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Support builds: Dotabuff 7-day meta has Spirit Breaker mostly at support-off (pos 4, S tier).
-- Stratz 7.42, week of 19 Nov 2026: pos 4, 188,857 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_wind_lace",
	"item_gauntlets",
	"item_magic_wand",
	"item_phase_boots",
	"item_invis_sword",
	"item_yasha_and_kaya",
	"item_ultimate_scepter",
	"item_ancient_janggo",
	"item_spirit_vessel",
	"item_ultimate_scepter_2",
	"item_blade_mail",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- One pair of boots in this build (user rule; tools/boots-check.js).
-- Stratz 7.42, week of 19 Nov 2026: pos 5, 47,976 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_wind_lace",
	"item_gauntlets",
	"item_magic_wand",
	"item_phase_boots",
	"item_invis_sword",
	"item_ultimate_scepter",
	"item_silver_edge",
	"item_ancient_janggo",
	"item_black_king_bar",
	"item_wind_waker",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local chargeOfDarknessAbility = SafeAbility(
	bot:GetAbilityByName("spirit_breaker_charge_of_darkness"),
	"spirit_breaker_charge_of_darkness",
	"spirit_breaker"
)
local bulldozeAbility =
	SafeAbility(bot:GetAbilityByName("spirit_breaker_bulldoze"), "spirit_breaker_bulldoze", "spirit_breaker")
local greaterBashAbility =
	SafeAbility(bot:GetAbilityByName("spirit_breaker_greater_bash"), "spirit_breaker_greater_bash", "spirit_breaker")
local planarPocketAbility =
	SafeAbility(bot:GetAbilityByName("spirit_breaker_planar_pocket"), "spirit_breaker_planar_pocket", "spirit_breaker")
local netherStrikeAbility =
	SafeAbility(bot:GetAbilityByName("spirit_breaker_nether_strike"), "spirit_breaker_nether_strike", "spirit_breaker")
local chargeOfDarknessDesire, chargeOfDarknessTarget
local bulldozeDesire
local planarPocketDesire
local netherStrikeDesire, netherStrikeTarget
local nearbyEnemies
if bot.chargeRetreat == nil then
	bot.chargeRetreat = false
end
local botTarget
local isEngaging
local isRetreating
local isAttacking
-- #208: the charge lock (maintainer, game 074 comment on the PR: "13:40 spirit breaker charged then immediately
-- cancel"). A move, attack or stop order ends Charge of Darkness at once, and the modes and shared systems (outpost
-- hold, push, defend, farm, team roam's snipe, the last-hit release) gave such orders during a charge: in games
-- 074-078 long charges ended 0.2-0.5s after they started with the target still 2000-15800 away and no cancel of ours
-- (charge-land started=1 cancel=none). While the charge modifier is up, those orders on this bot are dropped, except
-- in the retreat mode when the charge is not itself the escape (bot.chargeRetreat): retreating out of a bad charge
-- stays possible. This file's own stop and move orders call the class methods (CDOTA_Bot_Script.*) and pass.
-- [SHy-SB] charge-lock: the first blocked order of each charge; charge-lock-end: how many were blocked.
local CHARGE_MODIFIER = "modifier_spirit_breaker_charge_of_darkness"
local LOCKED_ORDERS = {
	"Action_MoveToLocation",
	"Action_MoveToUnit",
	"Action_MoveDirectly",
	"Action_MovePath",
	"Action_AttackUnit",
	"Action_AttackMove",
	"Action_ClearActions",
	"Action_PickUpRune",
	"Action_PickUpItem",
	"ActionPush_MoveToLocation",
	"ActionPush_MoveToUnit",
	"ActionPush_MoveDirectly",
	"ActionPush_AttackUnit",
	"ActionPush_AttackMove",
	"ActionQueue_MoveToLocation",
	"ActionQueue_MoveToUnit",
	"ActionQueue_MoveDirectly",
	"ActionQueue_AttackUnit",
	"ActionQueue_AttackMove",
}
-- Cast orders (Action_UseAbility*) are not in the list, so they pass the lock. The ones this file sends during a
-- charge (X.ChargeTick) are these: they do not end the charge (Bulldoze: datafeed hero 71, "Can be used while
-- charging"; Shadow Blade and Silver Edge: maintainer, game 102: "bulldoze and silver edge/lothar do not cancel
-- charge"). tests/test_spirit_breaker_charge_lock.lua checks that they reach the class method while charging.
X.CHARGE_CASTS = { spirit_breaker_bulldoze = true, item_invis_sword = true, item_silver_edge = true }
-- this charge: orders blocked, the first one (method@mode); reset once the modifier is gone
local chargeLock = { blocked = 0, first = nil }
-- #136 game 103: every charge's own trace (creep charges too), for X.ChargeEndTick. A charge at t=2291 ended 0.5s in,
-- 2407 from its target, with blocked=0, mode=26 and action=1, and a peel charge at t=274 never started (started=0):
-- nothing showed what ended or stopped them. Kept: the order (orderedAt, its mode, target, kind), the orders other
-- code gave between the order and the modifier (the 0.1s cast point, which the lock does not cover: phaseOrders,
-- phaseFirst), the last order that passed the lock and the last cast order during the charge (passed, cast), this
-- file's own stop (own), and the mode and action on the last think with the modifier.
local chargeEnd = { phaseOrders = 0, charging = false }
-- the order methods that are not locked but are recorded during a charge (cast orders do not end it: X.CHARGE_CASTS)
local RECORDED_CASTS = {
	"Action_UseAbility",
	"Action_UseAbilityOnEntity",
	"Action_UseAbilityOnLocation",
	"Action_UseAbilityOnTree",
}
local function chargeLocked()
	if not bot:HasModifier(CHARGE_MODIFIER) then
		return false
	end
	return bot:GetActiveMode() ~= BOT_MODE_RETREAT or bot.chargeRetreat == true
end
-- An order that went through: during the cast point (ordered, no modifier yet) it is counted; during the charge it is
-- kept as passed= (a move or attack) or cast= (a cast order, ability name).
local function noteChargeOrder(method, ability)
	local state = chargeEnd
	local where = method .. "@" .. tostring(bot:GetActiveMode())
	if ability ~= nil then
		local okName, name = pcall(ability.GetName, ability)
		if okName and name == "spirit_breaker_charge_of_darkness" then
			return
		end
		where = (okName and tostring(name) or "?") .. "@" .. tostring(bot:GetActiveMode())
	end
	if state.charging then
		-- the modifier may be gone already (the end read comes at the next ChargeEndTick): not part of the charge
		if not bot:HasModifier(CHARGE_MODIFIER) then
			return
		end
		if ability ~= nil then
			state.cast = where
		else
			state.passed = where
		end
	elseif state.orderedAt ~= nil and DotaTime() - state.orderedAt < 1.5 then
		state.phaseOrders = state.phaseOrders + 1
		state.phaseFirst = state.phaseFirst or where
	end
end
local function noteChargeLockBlock(method)
	chargeLock.blocked = chargeLock.blocked + 1
	if chargeLock.first ~= nil then
		return
	end
	local mode = bot:GetActiveMode()
	chargeLock.first = method .. "@" .. tostring(mode)
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-lock method=%s mode=%s escape=%s target=%s",
			DotaTime(),
			method,
			tostring(mode),
			tostring(bot.chargeRetreat == true),
			bot._chargeTarget ~= nil and not bot._chargeTarget:IsNull() and bot._chargeTarget:GetUnitName() or "-"
		)
	)
end
if CDOTA_Bot_Script ~= nil then
	for _, method in ipairs(LOCKED_ORDERS) do
		if CDOTA_Bot_Script[method] ~= nil then
			bot[method] = function(self, ...)
				if self == bot then
					local ok, locked = pcall(chargeLocked)
					if ok and locked then
						pcall(noteChargeLockBlock, method)
						return nil
					end
					if chargeEnd.charging or chargeEnd.orderedAt ~= nil then
						pcall(noteChargeOrder, method, nil)
					end
				end
				return CDOTA_Bot_Script[method](self, ...)
			end
		end
	end
	for _, method in ipairs(RECORDED_CASTS) do
		if CDOTA_Bot_Script[method] ~= nil then
			bot[method] = function(self, ability, ...)
				if self == bot and (chargeEnd.charging or chargeEnd.orderedAt ~= nil) and ability ~= nil then
					pcall(noteChargeOrder, method, ability)
				end
				return CDOTA_Bot_Script[method](self, ability, ...)
			end
		end
	end
end
-- Every think: once the charge is over, report the blocked orders and reset the count.
function X.ChargeLockTick()
	if bot:HasModifier(CHARGE_MODIFIER) or chargeLock.blocked == 0 then
		return
	end
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-lock-end blocked=%d first=%s",
			DotaTime(),
			chargeLock.blocked,
			chargeLock.first or "-"
		)
	)
	chargeLock.blocked, chargeLock.first = 0, nil
end
-- #136 game 103: all three charges that never started (charge-land started=0 at t=274, 632 and 635) were at Dark
-- Willow while her Shadow Realm was on (her realm lines: 270-275 and 628-633). The realm makes her untargetable
-- (maintainer decision on #203, 2026-12-01: "untargetable, not invulnerable"), so the charge order on her does not
-- take. No charge at a unit with the realm buff.
function X.ChargeUntargetable(unit)
	return unit ~= nil and not unit:IsNull() and unit:HasModifier("modifier_dark_willow_shadow_realm_buff")
end
function X.SkillsComplement()
	-- before every gate: the save charge needs each ally's HP history when the charge comes off cooldown
	X.SampleAllyHp()
	X.TraceFarCharge()
	-- before ChargeLockTick: the end read takes the blocked count
	X.ChargeEndTick()
	-- before the ability gate: a pending charge order ends or keeps its hold even while he casts (X.ChargePendingWatch)
	X.ChargePendingWatch()
	X.ChargeLockTick()
	X.TraceDisabled()
	X.BulldozeResultTick()
	-- #136 game 102: during a charge, Bulldoze against an incoming disable and Shadow Walk on the way in (these casts
	-- do not end the charge; the charge lock lets them through). Before the gate below: while charging it may say no.
	if bot:HasModifier(CHARGE_MODIFIER) and X.ChargeTick() then
		return
	end
	if Fu.CanNotUseAbility(bot) then
		X.NoteChargeAskGate("cant-use")
		return
	end
	local context = AbilityContext.Build(bot)
	isEngaging = context.isEngaging
	isRetreating = context.isRetreating
	isAttacking = Fu.IsAttacking(bot)
	nearbyEnemies = context.enemies
	if bot:HasModifier("modifier_spirit_breaker_charge_of_darkness") or chargeOfDarknessAbility:IsInAbilityPhase() then
		if bot.chargeRetreat and #nearbyEnemies == 0 then
			-- the class method: this file's own stop of the escape charge passes the charge lock (#136 game 103:
			-- named in charge-end-read own=; it printed nothing before)
			chargeEnd.own = "escape-safe"
			CDOTA_Bot_Script.Action_MoveToLocation(bot, bot:GetLocation() + RandomVector(150))
			bot.chargeRetreat = false
		end
		X.NoteChargeAskGate("charging")
		return
	end
	-- #136 game 104: a charge order that has not started yet is given once more, and no other order goes meanwhile
	if X.ChargePendingTick() then
		X.NoteChargeAskGate("pending")
		return
	end
	-- #136 game 102: Bulldoze before a disable lands. Before the charge ask (its wait returns early, up to 1s).
	local incomingWhy, incomingSpell, incomingTti = X.ConsiderBulldozeIncoming()
	if incomingWhy ~= nil then
		X.CastBulldoze(incomingWhy, incomingSpell, incomingTti)
		X.NoteChargeAskGate("bulldoze-incoming")
		return
	end
	-- #136 game 101: the outpost hold first, then the cast. A charge asked for is decided already: the charge rule is
	-- not asked again while the ask runs, because most of its branches read the active mode (engage, escape, push,
	-- farm, laning, Roshan), and the outpost mode the ask brings turns them off.
	-- #136 game 109: the landing outnumbered/tower gate is re-checked at cast time (same LandingWhy + counts as the
	-- first cancel): during the hold ask vision can catch up, and a charge that would cancel at since=0 is dropped
	-- instead (prefer don't-start over delaying cancel).
	local castNow = false
	if bot._chargeHoldAskAt ~= nil then
		local step = X.ChargeAskStep()
		if step == "wait" then
			return
		end
		chargeOfDarknessTarget = X.ChargeAskTarget()
		if step == "timeout-drop" then
			X.EndChargeAsk("timeout-drop", nil)
		elseif step == "stale" or chargeOfDarknessTarget == nil or not chargeOfDarknessAbility:IsFullyCastable() then
			X.EndChargeAsk(step == "stale" and "stale" or "dropped", nil)
		else
			bot.chargeRetreat = bot._chargeAskRetreat == true
			castNow = true
		end
	else
		-- after a timeout-drop, no new ask for a while except the escape charge (X.EndChargeAsk). The rule is not
		-- asked at all then unless he retreats, so it prints no charge line for a charge that cannot go.
		local backoff = DotaTime() < (bot._chargeAskOffUntil or -1)
		if backoff and not isRetreating then
			chargeOfDarknessDesire = 0
		else
			chargeOfDarknessDesire, chargeOfDarknessTarget = X.ConsiderChargeOfDarkness()
			if backoff and chargeOfDarknessDesire > 0 and bot.chargeRetreat ~= true then
				chargeOfDarknessDesire = 0
			end
		end
		if chargeOfDarknessDesire > 0 then
			if not X.ChargeAskStart(chargeOfDarknessTarget) then
				return
			end
			castNow = true
		end
	end
	if castNow then
		-- #136 game 109: drop when the landing gate (same as cancel) already fails at cast time
		if X.DropChargeIfLandingBad(chargeOfDarknessTarget) then
			return
		end
		X.EndChargeAsk("cast", chargeOfDarknessTarget)
		-- #136 game 103: no Bulldoze with the charge order (ordered in the same think, the charge order replaced it: 14
		-- bulldoze-miss why=charge against 1 cast). Maintainer: "bulldoze before charge is not wise, it would waste
		-- bulldoze"; after game 103: "no need to activate bulldoze upon arrival. use it when chasing or almost being
		-- disabled": X.ConsiderChaseBulldoze and X.ConsiderBulldozeIncoming).
		X.NoteChargeOrder(chargeOfDarknessTarget)
		bot._chargeCastPending = { at = DotaTime(), target = chargeOfDarknessTarget, retried = false }
		-- Read only by the [SHy-HUNT] trace (bots/lib/systems/hunt_trace.lua, #165).
		bot._chargeTarget = chargeOfDarknessTarget
		bot:Action_UseAbilityOnEntity(chargeOfDarknessAbility, chargeOfDarknessTarget)
		return
	end
	local bulldozeWhy, bulldozeExtra
	bulldozeDesire, bulldozeWhy, bulldozeExtra = X.ConsiderBulldoze()
	if bulldozeDesire > 0 then
		X.CastBulldoze(bulldozeWhy or "-", nil, nil, bulldozeExtra)
		return
	end
	-- datafeed: Planar Pocket is unit-target (behavior 8, target team both), not no-target
	local pocketTarget
	planarPocketDesire, pocketTarget = X.ConsiderPlanarPocket()
	if planarPocketDesire > 0 and pocketTarget ~= nil then
		bot:Action_UseAbilityOnEntity(planarPocketAbility, pocketTarget)
		return
	end
	netherStrikeDesire, netherStrikeTarget = X.ConsiderNetherStrike()
	if netherStrikeDesire > 0 then
		bot:Action_UseAbilityOnEntity(netherStrikeAbility, netherStrikeTarget)
		return
	end
end
function X.ConsiderChargeOfDarkness()
	if
		not chargeOfDarknessAbility:IsFullyCastable() or bot:HasModifier("modifier_spirit_breaker_charge_of_darkness")
	then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if not isRetreating then
		bot.chargeRetreat = false
	end
	-- the kind of a creep charge (X.CreepCharge), for charge-end-read / charge-nostart kind=
	chargeEnd.pickKind = nil
	local bashRadius = chargeOfDarknessAbility:GetSpecialValueInt("bash_radius")
	botTarget = Fu.GetProperTarget(bot)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not Fu.IsLocationInChrono(enemyHero:GetLocation())
		then
			local alliesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1600, true, BOT_MODE_NONE)
			if alliesNearEnemy ~= nil and nearbyEnemies and #alliesNearEnemy >= #nearbyEnemies then
				if enemyHero:IsChanneling() then
					-- a channel interrupt keeps its own gate (above); only the log is new (#47 game 100)
					X.LogChannelCharge(enemyHero)
					return BOT_ACTION_DESIRE_HIGH, enemyHero
				end
			end
		end
	end
	-- #136 game 102: an ally ganked next to him (the save rule covers 1600+ only)
	local peelTarget = X.ConsiderPeelCharge()
	if peelTarget ~= nil then
		return BOT_ACTION_DESIRE_HIGH, peelTarget
	end
	-- #47: a long charge to another lane, to save a ganked ally (also in the laning phase) or join a teamfight
	local farTarget = X.ConsiderFarCharge()
	if farTarget ~= nil then
		return BOT_ACTION_DESIRE_HIGH, farTarget
	end
	if isEngaging then
		local bestTarget = nil
		local highestDamage = 0
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not Fu.IsLocationInChrono(enemyHero:GetLocation())
				and not enemyHero:HasModifier("modifier_legion_commander_duel")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not X.ChargeUntargetable(enemyHero)
			then
				local alliesNearTarget = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearTarget = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				local estimatedDamage = enemyHero:GetEstimatedDamageToTarget(true, bot, 5, DAMAGE_TYPE_ALL)
				if
					alliesNearTarget ~= nil
					and enemiesNearTarget
					and #alliesNearTarget >= #enemiesNearTarget
					and estimatedDamage > highestDamage
				then
					highestDamage = estimatedDamage
					bestTarget = enemyHero
				end
			end
		end
		-- #47 game 100: the landing gate and the log (X.NearChargeAllowed, defined below the helpers it calls)
		if bestTarget ~= nil and X.NearChargeAllowed("engage", bestTarget, nil) then
			return BOT_ACTION_DESIRE_HIGH, bestTarget
		end
	end
	if
		isRetreating
		and Fu.GetHP(bot) < ChargeRules.ESCAPE_HP
		and Fu.IsValidHero(nearbyEnemies[1])
		and Fu.IsInRange(bot, nearbyEnemies[1], ChargeRules.ESCAPE_ENEMY_RANGE)
	then
		-- #136 game 103: a creep toward home that he lives to get clear on (X.ConsiderEscapeCharge)
		local escapeTarget = X.ConsiderEscapeCharge()
		if escapeTarget ~= nil then
			bot.chargeRetreat = true
			return BOT_ACTION_DESIRE_HIGH, escapeTarget
		end
	end
	if Fu.IsPushing(bot) then
		local aoeLocation =
			bot:FindAoELocation(true, false, bot:GetLocation(), bot:GetCurrentVisionRange(), bashRadius, 0, 0)
		local laneCreeps = bot:GetNearbyLaneCreeps(bashRadius, true)
		if
			laneCreeps ~= nil
			and #laneCreeps >= 4
			and aoeLocation.count >= 4
			and X.CreepCharge("push", laneCreeps[4])
		then
			return BOT_ACTION_DESIRE_HIGH, laneCreeps[4]
		end
	end
	if Fu.IsFarming(bot) then
		local aoeLocation =
			bot:FindAoELocation(true, false, bot:GetLocation(), bot:GetCurrentVisionRange(), bashRadius, 0, 0)
		if isAttacking and Fu.GetMP(bot) > 0.25 then
			local neutralCreeps = bot:GetNearbyNeutralCreeps(bashRadius)
			if
				neutralCreeps ~= nil
				and (
					#neutralCreeps >= 3 and aoeLocation.count >= 3
					or #neutralCreeps >= 2 and neutralCreeps[1]:IsAncientCreep() and aoeLocation.count >= 2
				)
			then
				if Fu.CanBeAttacked(neutralCreeps[1]) and X.CreepCharge("farm", neutralCreeps[2]) then
					return BOT_ACTION_DESIRE_HIGH, neutralCreeps[2]
				end
			end
			local laneCreeps = bot:GetNearbyLaneCreeps(bashRadius, true)
			if laneCreeps ~= nil and #laneCreeps >= 3 and aoeLocation.count >= 3 then
				-- fix: returned neutralCreeps[3] (may be nil) instead of the lane creep laneCreeps[3]
				if Fu.CanBeAttacked(laneCreeps[1]) and X.CreepCharge("farm", laneCreeps[3]) then
					return BOT_ACTION_DESIRE_HIGH, laneCreeps[3]
				end
			end
		end
	end
	if Fu.IsLaning(bot) then
		local lowHpCreepCount = 0
		local lowHpCreeps = {}
		local laneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		for _, creep in pairs(laneCreeps) do
			if Fu.IsValid(creep) and Fu.GetHP(creep) <= 0.33 then
				local nearbyTowers = creep:GetNearbyTowers(700, false)
				if nearbyTowers ~= nil and #nearbyTowers == 0 then
					lowHpCreepCount = lowHpCreepCount + 1
					table.insert(lowHpCreeps, creep)
				end
			end
		end
		if
			lowHpCreepCount >= 2
			and Fu.GetMP(bot) > 0.25
			and Fu.CanBeAttacked(lowHpCreeps[1])
			and nearbyEnemies ~= nil
			and #nearbyEnemies == 0
			and greaterBashAbility:IsTrained()
			and greaterBashAbility:GetLevel() >= 2
			and X.CreepCharge("laning", lowHpCreeps[2])
		then
			return BOT_ACTION_DESIRE_HIGH, lowHpCreeps[2]
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(bot, botTarget, 500)
			and isAttacking
			and X.CreepCharge("roshan", botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, 500)
			and isAttacking
			and X.CreepCharge("tormentor", botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsGoingOnSomeone(allyHero)
			and not Fu.IsMeepoClone(allyHero)
			and not allyHero:IsIllusion()
			and not allyHero:HasModifier("modifier_arc_warden_tempest_double")
		then
			local allyTarget = allyHero:GetAttackTarget()
			if
				Fu.IsValidTarget(allyTarget)
				and Fu.CanCastOnNonMagicImmune(allyTarget)
				and not Fu.IsSuspiciousIllusion(allyTarget)
				and not Fu.IsLocationInChrono(allyTarget:GetLocation())
			then
				local distance = GetUnitToUnitDistance(bot, allyTarget)
				if
					(Fu.IsChasingTarget(allyHero, allyTarget) or Fu.IsAttacking(allyHero))
					and distance > 600
					and distance < 1900
					and X.NearChargeAllowed("ally-target", allyTarget, allyHero)
				then
					-- fix: charge the ally's validated target allyTarget, not our own (possibly nil) botTarget
					return BOT_ACTION_DESIRE_HIGH, allyTarget
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- #47: the long charge to another lane. Each ally's HP is sampled every 0.2s (player ID -> samples) so the save
-- knows how fast the ally is losing HP; the rules are in bots/lib/systems/charge_rules.lua.
local allyHpSamples = {}
-- his own HP (#136 game 103: the escape charge's time to die, X.ConsiderEscapeCharge)
local selfHpSamples = {}
local lastHpSampleTime = -99
local lastFarChargeLog = -99
local lastFarSkipWhy, lastFarSkipLog = nil, -99
-- the peel's skip lines have their own throttle (evaluated all through the laning phase, they would take the far
-- charges' 3s slot): { key, at }
local peelSkipLog = { key = nil, at = -99 }
-- the last long charge ordered: { kind, ally, target, eta, dist, ordered, started, cancelWhy, cancelAt, moveTried }
-- until its charge-land line
local farChargeTrace = nil
-- #136 game 110: the start gates' own state. mazes: enemy Bramble Maze cast spots { at, x, y } (ChargeRules.InFreshMaze,
-- filled by the cast listener next to bulldozeState); hitLowUntil: a hit-low skip on a real hit holds until then
-- (ChargeRules.HIT_LOW_HOLD).
local chargeGate = { mazes = {}, hitLowUntil = -99 }
-- An enemy Bramble Maze cast at location (the cast listener next to bulldozeState; tests call it directly). Spots older
-- than ChargeRules.MAZE_FRESH are dropped.
function X.NoteEnemyMaze(location)
	local now = DotaTime()
	local kept = {}
	for _, maze in ipairs(chargeGate.mazes) do
		if now - maze.at <= ChargeRules.MAZE_FRESH then
			kept[#kept + 1] = maze
		end
	end
	kept[#kept + 1] = { at = now, x = location.x, y = location.y }
	chargeGate.mazes = kept
end
-- [SHy-SB] charge-land: once the charge modifier is gone, eta= (the estimate) against took= (order to end) and
-- targetDist= (near 0: it reached the target), so the next game measures the speed cap / windup assumptions.
function X.TraceFarCharge()
	local trace = farChargeTrace
	if trace == nil then
		return
	end
	local charging = bot:HasModifier("modifier_spirit_breaker_charge_of_darkness")
	if charging then
		trace.started = true
		-- the first think the charge modifier reads: the windup's start for the re-check (#136 game 106)
		trace.chargeStartAt = trace.chargeStartAt or DotaTime()
		-- for the end line: the mode during the charge (a change of mode right before the end points at its Think)
		trace.chargeMode = bot:GetActiveMode()
		if trace.cancelWhy == nil then
			X.CheckFarChargeCancel(trace)
		elseif not trace.moveTried and DotaTime() - trace.cancelAt >= 0.3 then
			-- the stop did not end the charge: try a move order home (which order cancels it is unverified)
			trace.moveTried = true
			CDOTA_Bot_Script.Action_MoveToLocation(bot, Fu.GetTeamFountain())
		end
		return
	end
	-- an ask still open (X.ChargeAskStart): not ordered yet, so nothing to end (game 105 t=1921: charge-land started=0
	-- for an ask never ordered); a stale or dropped ask drops the trace (X.EndChargeAsk)
	if not trace.started and (bot._chargeHoldAskAt ~= nil or DotaTime() - trace.ordered < 1) then
		return
	end
	local target = trace.target
	if trace.endedAt == nil then
		-- The end state is read now: ChargeLockTick resets the blocked count right after this call. The target is
		-- read 0.1s later (#47 game 099 t=907: Lina died the think the charge ended, and charge-land printed her as
		-- targetState=ok targetDist=1937 because IsAlive still said yes that think).
		-- Why a charge ended early when no cancel of ours did it (#208: started=1, took 0.2-0.5s, the target far):
		-- blocked= orders the charge lock dropped (an order that got through ends the charge), self= a disable on
		-- him (the ability has ROOT_DISABLES: a root ends it), targetState= the target (gone, invulnerable, debuff
		-- immune: the charge does not pierce it, datafeed immunity 4), mode=/endMode= the mode during the charge
		-- and at its end, action= his action at its end.
		trace.endedAt = DotaTime()
		trace.endBlocked = chargeLock.blocked
		trace.endMode = bot:GetActiveMode()
		trace.selfState = "ok"
		if bot:IsRooted() then
			trace.selfState = "rooted"
		elseif bot:IsStunned() then
			trace.selfState = "stunned"
		elseif bot:IsHexed() then
			trace.selfState = "hexed"
		end
		local okAction, action = pcall(function()
			return bot:GetCurrentActionType()
		end)
		trace.action = okAction and tostring(action) or "?"
		trace.targetDist = -1
		if target ~= nil and not target:IsNull() and target:IsAlive() and target:CanBeSeen() then
			trace.targetDist = GetUnitToUnitDistance(bot, target)
		end
		return
	end
	if DotaTime() - trace.endedAt < 0.1 then
		return
	end
	farChargeTrace = nil
	local targetDist = trace.targetDist
	local targetState = "ok"
	if target == nil or target:IsNull() then
		targetState = "gone"
	elseif not target:IsAlive() or target:GetHealth() <= 0 then
		targetState = "dead"
	elseif not target:CanBeSeen() then
		targetState = "unseen"
	elseif target:IsInvulnerable() then
		targetState = "invulnerable"
	elseif target:IsMagicImmune() then
		targetState = "immune"
	end
	if targetState == "dead" or targetState == "gone" then
		targetDist = -1
	end
	print(string.format(
		"[SHy-SB] t=%.0f spirit_breaker charge-land why=%s started=%d eta=%.1f took=%.1f dist=%d targetDist=%d cancel=%s stopped=%s cancelLag=%.1f blocked=%d self=%s targetState=%s mode=%s endMode=%s action=%s",
		trace.endedAt,
		trace.kind,
		trace.started and 1 or 0,
		trace.eta,
		trace.endedAt - trace.ordered,
		trace.dist,
		targetDist,
		trace.cancelWhy or "none",
		-- which order ended the cancelled charge: the stop (clear), the later move, or neither yet
		trace.cancelWhy == nil and "-" or trace.moveTried and "move" or "clear",
		trace.cancelAt ~= nil and trace.endedAt - trace.cancelAt or -1,
		trace.endBlocked,
		trace.selfState,
		targetState,
		tostring(trace.chargeMode or "-"),
		tostring(trace.endMode),
		trace.action
	))
end
function X.SampleAllyHp()
	local now = DotaTime()
	if now - lastHpSampleTime < 0.2 then
		return
	end
	lastHpSampleTime = now
	if bot:IsAlive() then
		ChargeRules.PushSample(selfHpSamples, now, bot:GetHealth())
	else
		selfHpSamples = {}
	end
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot then
			local id = member:GetPlayerID()
			if member:IsAlive() then
				allyHpSamples[id] = allyHpSamples[id] or {}
				ChargeRules.PushSample(allyHpSamples[id], now, member:GetHealth())
			else
				allyHpSamples[id] = nil
			end
		end
	end
end
local function shortName(unit)
	return unit ~= nil and string.gsub(unit:GetUnitName(), "npc_dota_hero_", "") or "-"
end
-- Seconds from the cast to the arrival, his move speed and the charge bonus used. Datafeed hero_id=71 (2026-11-22): movement_speed 275/325/375/425 bonus,
-- windup_time 1.5, min_movespeed_bonus_pct 25, AbilityCastPoint 0.1; read from the ability, these are fallbacks.
-- The windup values (windup_time, min_movespeed_bonus_pct; datafeed hero_id=71 re-read 2026-12-03: 1.5 and 25).
function X.ChargeWindup()
	local windup = chargeOfDarknessAbility:GetSpecialValueFloat("windup_time")
	if windup == nil or windup <= 0 then
		windup = 1.5
	end
	local minPct = chargeOfDarknessAbility:GetSpecialValueInt("min_movespeed_bonus_pct")
	if minPct == nil or minPct <= 0 then
		minPct = 25
	end
	return windup, minPct
end
local function chargeEta(dist)
	local bonus = chargeOfDarknessAbility:GetSpecialValueInt("movement_speed")
	if bonus == nil or bonus <= 0 then
		bonus = 275 + 50 * math.max(0, chargeOfDarknessAbility:GetLevel() - 1)
	end
	local windup, minPct = X.ChargeWindup()
	local moveSpeed = bot:GetCurrentMovementSpeed()
	-- No speed cap: the charge is faster than 550 (charge_rules.lua, measured in games 074-078).
	return ChargeRules.ChargeEta(dist, moveSpeed, bonus, windup, minPct, 0.1, nil), moveSpeed, bonus
end
-- Fu.CanCastOnNonMagicImmune: visible, not magic immune, not invulnerable, not an illusion; and not in Dark Willow's
-- Shadow Realm (X.ChargeUntargetable)
local function canChargeHero(enemyHero)
	return Fu.IsValidHero(enemyHero)
		and not X.ChargeUntargetable(enemyHero)
		and Fu.CanCastOnNonMagicImmune(enemyHero)
		and not Fu.IsSuspiciousIllusion(enemyHero)
		and not Fu.IsLocationInChrono(enemyHero:GetLocation())
end
-- the standing enemy tower whose range covers location, or nil
local function standingEnemyTowerAt(location)
	for _, building in pairs(GetUnitList(UNIT_LIST_ENEMY_BUILDINGS)) do
		if
			Fu.IsValidBuilding(building)
			and building:IsTower()
			and GetUnitToLocationDistance(building, location) <= ChargeRules.TOWER_RANGE
		then
			return building
		end
	end
	return nil
end
-- enemy heroes at a spot: the ones we see, or more when the last-seen info (3s) or incoming TPs say so
local function enemyCountNear(location, visible)
	return math.max(#visible, #Fu.Utils.GetLastSeenEnemyIdsNearLocation(location, 1200))
end
-- Our heroes without him and enemy heroes where a charge onto a target at location lands: allies alive within 1600,
-- enemies within 1200 (enemyCountNear). The start gates and the running re-check (X.CheckFarChargeCancel) count
-- the same way, so a charge never starts in a state its first re-check cancels (game 100 t=755: a fight charge
-- started at ours=4 enemies=1 counted around the fight centre, cancelled 0.2s later at ours=2 enemies=4 counted at
-- the target; t=1431 a save the same way).
local function landingCounts(location)
	local allies = 0
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member ~= bot
			and member:IsAlive()
			and GetUnitToLocationDistance(member, location) <= 1600
		then
			allies = allies + 1
		end
	end
	return allies, enemyCountNear(location, Fu.GetEnemiesNearLoc(location, 1200))
end
-- #136 game 109 t=1580/1849: a save started at ours=3 enemies=2 (or 2 v 2), then charge-cancel why=outnumbered at
-- since=0.0 with enemies=4 (or 3). Charge of Darkness shares the target's vision, so the first re-check saw heroes
-- the start never counted around a lone visible target; the ganked ally was already in that fight. For save/peel,
-- take the worse of the target spot and the ally spot (ChargeRules.WorseLanding); fight/engage stay target-only.
-- allies returned without him (ChargeSkipWhy adds 1); same shape as landingCounts.
local function chargeLandingCounts(targetLoc, allyLoc)
	local allies, enemies = landingCounts(targetLoc)
	if allyLoc == nil then
		return allies, enemies
	end
	local aAllies, aEnemies = landingCounts(allyLoc)
	local ours, en = ChargeRules.WorseLanding(allies + 1, enemies, aAllies + 1, aEnemies)
	return ours - 1, en
end
-- Kinds that have no hero-landing outnumbered/tower gate (creep charges, escape).
local function noLandingGate(kind)
	return kind == "push"
		or kind == "farm"
		or kind == "escape"
		or kind == "laning"
		or kind == "roshan"
		or kind == "tormentor"
		or kind == "channel"
end
-- Re-check the landing gate with the same counts cancel will use (at cast time, after the hold ask). True: dropped
-- (logged charge-skip why=outnumbered|tower with ours=/enemies= matching the cancel fields). False: still ok to cast.
function X.DropChargeIfLandingBad(target)
	if target == nil or target:IsNull() then
		return false
	end
	-- only hero-landing kinds that logged a charge why= line: no trace (creep tests, stub asks) or a creep/escape
	-- kind must not drop the cast
	local kind = farChargeTrace ~= nil and farChargeTrace.kind or nil
	if kind == nil or noLandingGate(kind) then
		return false
	end
	local ally = farChargeTrace ~= nil and farChargeTrace.ally or nil
	local allyLoc = nil
	if
		(kind == "save" or kind == "peel" or kind == "ally-target")
		and ally ~= nil
		and not ally:IsNull()
		and ally:IsAlive()
	then
		allyLoc = ally:GetLocation()
	end
	local targetLoc = target:GetLocation()
	local allies, enemies = chargeLandingCounts(targetLoc, allyLoc)
	local ours = allies + 1
	local tower = standingEnemyTowerAt(targetLoc) ~= nil
	-- #136 game 110: the start gate's save / peel margin (why=even) and a fresh Bramble Maze (why=maze) again here
	local why = ChargeRules.StartLandingWhy(kind, ours, enemies, tower)
	if why == nil and ChargeRules.InFreshMaze(chargeGate.mazes, DotaTime(), targetLoc.x, targetLoc.y) then
		why = "maze"
	end
	if why == nil then
		return false
	end
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-skip why=%s kind=%s ally=%s target=%s eta=%.1f limit=%d dist=%d ours=%d enemies=%d hit=%s hitBy=%d allyHp=%.2f hp=%.2f ttd=%.1f burst=%.1f fight=%d/%d burstFrom=%d",
			DotaTime(),
			why,
			kind or "-",
			shortName(ally),
			shortName(target),
			farChargeTrace ~= nil and farChargeTrace.eta or 0,
			0,
			farChargeTrace ~= nil and farChargeTrace.dist or 0,
			ours,
			enemies,
			"?",
			0,
			-1,
			Fu.GetHP(bot),
			-1,
			-1,
			-1,
			-1,
			-1
		)
	)
	X.EndChargeAsk("dropped", nil)
	if farChargeTrace ~= nil and farChargeTrace.target == target then
		farChargeTrace = nil
	end
	return true
end
-- #136 game 107 (t=1510, t=1721: peels for Templar Assassin in a 5 v 5 and a 4 v 4, she died 1-2s after the cast): a
-- save or peel in a team fight around the ally (ChargeRules.IsTeamFight: him + our heroes within 1600 of the ally, the
-- enemy heroes within 1200, as landingCounts counts) adds to the burst every visible enemy hero within
-- FIGHT_BURST_RADIUS of the ally that is not hitting it yet (others: the enemy heroes near the ally that did not hit it).
-- Sets s.teamFight, s.fightOurs, s.fightEnemies, s.burstFrom and returns the burst damage to use.
local function fightBurst(s, ally, others, burstDamage)
	local allyLoc = ally:GetLocation()
	local fightAllies, fightEnemies = landingCounts(allyLoc)
	s.fightOurs, s.fightEnemies = fightAllies + 1, fightEnemies
	s.teamFight = ChargeRules.IsTeamFight(s.fightOurs, s.fightEnemies)
	s.burstFrom = s.hitBy or 0
	if not s.teamFight then
		return burstDamage
	end
	for _, enemyHero in ipairs(others) do
		if
			enemyHero:CanBeSeen()
			and GetUnitToLocationDistance(enemyHero, allyLoc) <= ChargeRules.FIGHT_BURST_RADIUS
		then
			burstDamage = burstDamage
				+ (enemyHero:GetEstimatedDamageToTarget(true, ally, ChargeRules.BURST_WINDOW, DAMAGE_TYPE_ALL) or 0)
			s.burstFrom = s.burstFrom + 1
		end
	end
	return burstDamage
end
-- the travel-time limit the skip line prints: the save's, the fight's, none (0) for a near charge
local function etaLimit(kind)
	if kind == "save" then
		return ChargeRules.MAX_SAVE_ETA
	elseif kind == "fight" then
		return ChargeRules.MAX_FIGHT_ETA
	end
	return 0
end
-- On change (the same reason again after 30s), at most every 3s; "no-gank" (any ally taking lane harass) never.
local function logFarSkip(why, kind, ally, target, s)
	if why == "no-gank" then
		return
	end
	-- #136 game 110: a hit-low skip on a real hit holds HIT_LOW_HOLD (readHitRecent), every kind
	if why == "hit-low" and s.hitRaw then
		chargeGate.hitLowUntil = DotaTime() + ChargeRules.HIT_LOW_HOLD
	end
	local key = why .. kind .. shortName(ally)
	if kind == "peel" then
		-- no HP history yet: a fraction of a second after the game starts or an ally respawns, not a decision
		if why == "no-sample" then
			return
		end
		local sincePeel = DotaTime() - peelSkipLog.at
		if sincePeel < 3 or key == peelSkipLog.key and sincePeel < 30 then
			return
		end
		peelSkipLog.key, peelSkipLog.at = key, DotaTime()
	else
		local sinceLog = DotaTime() - lastFarSkipLog
		if sinceLog < 3 or key == lastFarSkipWhy and sinceLog < 30 then
			return
		end
		lastFarSkipWhy, lastFarSkipLog = key, DotaTime()
	end
	print(string.format(
		"[SHy-SB] t=%.0f spirit_breaker charge-skip why=%s kind=%s ally=%s target=%s eta=%.1f limit=%d dist=%d ours=%d enemies=%d hit=%s hitBy=%d allyHp=%.2f hp=%.2f ttd=%.1f burst=%.1f fight=%d/%d burstFrom=%d",
		DotaTime(),
		why,
		kind,
		shortName(ally),
		shortName(target),
		s.eta or 0,
		etaLimit(kind),
		s.dist or 0,
		(s.allies or 0) + 1,
		s.enemies or 0,
		s.hit and "yes" or "no",
		s.hitBy or 0,
		s.allyHpRatio or -1,
		s.selfHp or -1,
		-- #136 game 106: the start margin's inputs (-1: not read)
		(s.allyHp ~= nil and s.lossRate ~= nil) and math.min(ChargeRules.TimeToDie(s.allyHp, s.lossRate), 99) or -1,
		s.burstTtd ~= nil and math.min(s.burstTtd, 99) or -1,
		-- #136 game 107: the team fight around the ally (ours/enemies there) and the heroes in the burst read
		s.fightOurs or -1,
		s.fightEnemies or -1,
		s.burstFrom or -1
	))
end
local function logFarCharge(kind, ally, target, s, ttd)
	-- ms, bonus: his speed before the cast and the charge bonus, for the running re-check's time left (#136 game 106)
	-- #136 game 110: the trace is set before the line's 3s throttle. A decision inside the throttle had no trace, and
	-- X.DropChargeIfLandingBad lets a charge with no trace go unchecked (and no cancel re-check ran on the way).
	farChargeTrace = {
		kind = kind,
		ally = ally,
		target = target,
		eta = s.eta,
		dist = s.dist,
		ordered = DotaTime(),
		ms = s.ms,
		bonus = s.bonus,
	}
	if DotaTime() - lastFarChargeLog < 3 then
		return
	end
	lastFarChargeLog = DotaTime()
	print(string.format(
		"[SHy-SB] t=%.0f spirit_breaker charge why=%s ally=%s target=%s eta=%.1f ours=%d enemies=%d down=%d dist=%d ttd=%.1f hitBy=%d hit=%s away=%s hp=%.2f ms=%d bonus=%d allyHp=%.2f burst=%.1f fight=%d/%d burstFrom=%d",
		DotaTime(),
		kind,
		shortName(ally),
		shortName(target),
		s.eta,
		s.allies + 1,
		s.enemies,
		s.enemies - s.allies - 1,
		s.dist,
		math.min(ttd or 99, 99),
		s.hitBy or 0,
		s.hit and "yes" or "no",
		s.away and "yes" or "no",
		s.selfHp,
		s.ms or 0,
		s.bonus or 0,
		s.allyHpRatio or -1,
		s.burstTtd ~= nil and math.min(s.burstTtd, 99) or -1,
		-- #136 game 107: the team fight around the ally (ours/enemies there) and the heroes in the burst read
		s.fightOurs or -1,
		s.fightEnemies or -1,
		s.burstFrom or -1
	))
end
-- Is he being hit, and does a charge onto target head away from the enemy heroes hitting him (ChargeRules.IsAway)?
-- Attackers: the enemy heroes near him that damaged him in the last ENGAGE_HIT_WINDOW seconds (unseen ones can't be
-- placed: not away). #136 game 110: the same window as the hit-low gate (was 1.5s against its 2s).
local function escapeState(target)
	local hit = bot:WasRecentlyDamagedByAnyHero(ChargeRules.ENGAGE_HIT_WINDOW)
	if not hit or target == nil then
		return hit, false
	end
	local attackers = {}
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and bot:WasRecentlyDamagedByHero(enemyHero, ChargeRules.ENGAGE_HIT_WINDOW) then
			local loc = enemyHero:GetLocation()
			attackers[#attackers + 1] = { x = loc.x, y = loc.y }
		end
	end
	local myLoc, targetLoc = bot:GetLocation(), target:GetLocation()
	return hit, ChargeRules.IsAway({ x = myLoc.x, y = myLoc.y }, { x = targetLoc.x, y = targetLoc.y }, attackers)
end
-- s.hitRaw: an enemy hero hit him in the last ENGAGE_HIT_WINDOW seconds; s.hitRecent: that, or a hit-low skip on a real
-- hit less than HIT_LOW_HOLD ago (#136 game 110 t=872: skip hit=yes, then the cast a second later with hit=no).
local function readHitRecent(s)
	s.hitRaw = bot:WasRecentlyDamagedByAnyHero(ChargeRules.ENGAGE_HIT_WINDOW)
	s.hitRecent = s.hitRaw or DotaTime() < chargeGate.hitLowUntil
end
-- The start gate of a charge that lands next to an enemy hero: ChargeRules.ChargeSkipWhy, then (#136 game 110) the save /
-- peel landing margin (ChargeRules.StartLandingWhy: why=even) and a fresh Bramble Maze at the landing (why=maze).
-- loc: the landing (the target's location). The cast-time re-check (X.DropChargeIfLandingBad) asks the last two again.
local function startGateWhy(s, loc)
	local why = ChargeRules.ChargeSkipWhy(s)
	if why ~= nil then
		return why
	end
	why = ChargeRules.StartLandingWhy(s.kind, (s.allies or 0) + 1, s.enemies, s.tower)
	if why ~= nil then
		return why
	end
	if loc ~= nil and ChargeRules.InFreshMaze(chargeGate.mazes, DotaTime(), loc.x, loc.y) then
		return "maze"
	end
	return nil
end
-- #208 (game 072 t=863-883: a save charge ran him into four heroes under Dire's mid tier 1): a running long charge
-- is re-checked every 0.2s (about 140 units at 700 speed, inside the 300 tower margin) and cancelled when he
-- would land outnumbered, the save is no longer needed, or the target is under a standing enemy tower and the
-- fight there is not ours (ChargeRules.CancelWhy). The cancel is a stop order (Action_ClearActions(true)), then a
-- move home 0.3s later if he is still charging; charge-land's stopped= shows which one ended it.
function X.CheckFarChargeCancel(trace)
	local now = DotaTime()
	if now - (trace.lastCheck or -99) < 0.2 then
		return
	end
	trace.lastCheck = now
	local target = trace.target
	if target == nil or target:IsNull() or not target:IsAlive() then
		-- the charge retargets the nearest enemy unit by itself (datafeed): leave it
		return
	end
	local targetLoc = target:GetLocation()
	-- same counts as the start gates (chargeLandingCounts: save/peel/ally-target also read the ally spot; #136 game 109)
	local allyLoc = nil
	if
		(trace.kind == "save" or trace.kind == "peel" or trace.kind == "ally-target")
		and trace.ally ~= nil
		and not trace.ally:IsNull()
		and trace.ally:IsAlive()
	then
		allyLoc = trace.ally:GetLocation()
	end
	local allies, enemies = chargeLandingCounts(targetLoc, allyLoc)
	local ours = allies + 1
	local tower = standingEnemyTowerAt(targetLoc)
	local c = {
		kind = trace.kind,
		distLeft = GetUnitToUnitDistance(bot, target),
		ours = ours,
		enemies = enemies,
		tower = tower ~= nil,
		towerDist = tower ~= nil and GetUnitToUnitDistance(bot, tower) or nil,
	}
	if trace.kind == "save" then
		local ally = trace.ally
		c.allyDead = ally == nil or ally:IsNull() or not ally:IsAlive()
		if not c.allyDead then
			local safe = ChargeRules.AllySafe(
				#Fu.GetEnemiesNearLoc(ally:GetLocation(), 1200),
				GetUnitToLocationDistance(ally, Fu.GetTeamFountain()) < 2500,
				ally:WasRecentlyDamagedByAnyHero(1.5),
				ChargeRules.LossRate(allyHpSamples[ally:GetPlayerID()] or {}, now, ally:GetHealth()),
				Fu.GetHP(ally)
			)
			trace.safeSince = safe and (trace.safeSince or now) or nil
			c.allySafeFor = trace.safeSince ~= nil and now - trace.safeSince or 0
		end
	end
	-- #136 game 105 25:16: the ganked ally counts at the landing only while it will still be alive there (its time to
	-- die longer than the time left to the landing); ChargeRules.CancelWhy "ally-dying".
	-- #136 game 106: the time left was distLeft / his speed now, which during the windup is the slow start (eta-left 9.1
	-- for a 6.4 charge 0.2s in, 3.2 for 2.2): now ChargeRules.ChargeEtaLeft from his speed before the cast, the bonus
	-- and the windup left (src=trace); his speed now only when the trace has no start speed (src=speed). No ally-dying
	-- cancel in the first DYING_GRACE seconds (c.sinceStart).
	local sinceStart = now - (trace.chargeStartAt or now)
	c.sinceStart = sinceStart
	local etaLeft, etaSrc
	if trace.ms ~= nil and trace.bonus ~= nil and trace.ms > 0 then
		local windup, minPct = X.ChargeWindup()
		etaLeft = ChargeRules.ChargeEtaLeft(c.distLeft, trace.ms, trace.bonus, sinceStart, windup, minPct)
		etaSrc = "trace"
	else
		etaLeft = c.distLeft / math.max(bot:GetCurrentMovementSpeed(), 1)
		etaSrc = "speed"
	end
	local allyTtd = -1
	if trace.kind == "save" or trace.kind == "peel" then
		local ally = trace.ally
		if
			ally ~= nil
			and not ally:IsNull()
			and ally:IsAlive()
			and GetUnitToLocationDistance(ally, targetLoc) <= 1600
		then
			local rate = ChargeRules.LossRate(allyHpSamples[ally:GetPlayerID()] or {}, now, ally:GetHealth())
			local ttd = ChargeRules.TimeToDie(ally:GetHealth(), rate)
			c.allyDying = ttd <= etaLeft
			allyTtd = math.min(ttd, 99)
		end
	end
	local why = ChargeRules.CancelWhy(c)
	if why == nil then
		return
	end
	-- #136 game 110: the enemy heroes in sight at the landing (target and ally spots), so a cancel names who it saw
	local names, named = {}, {}
	for _, loc in ipairs({ targetLoc, allyLoc }) do
		for _, enemyHero in ipairs(Fu.GetEnemiesNearLoc(loc, 1200)) do
			local name = shortName(enemyHero)
			if not named[name] then
				named[name] = true
				names[#names + 1] = name
			end
		end
	end
	trace.cancelWhy, trace.cancelAt = why, now
	-- the class method: this file's own cancel passes the charge lock
	CDOTA_Bot_Script.Action_ClearActions(bot, true)
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-cancel why=%s kind=%s ally=%s target=%s etaLeft=%.1f src=%s since=%.1f ours=%d enemies=%d names=%s distLeft=%d towerDist=%d allyTtd=%.1f",
			now,
			why,
			trace.kind,
			shortName(trace.ally),
			shortName(target),
			etaLeft,
			etaSrc,
			sinceStart,
			ours,
			enemies,
			#names > 0 and table.concat(names, ",") or "-",
			c.distLeft,
			c.towerDist or -1,
			allyTtd
		)
	)
end
-- The charge target 1600+ away: the enemy hero hurting a ganked ally (save), else the best enemy at a teamfight
-- (fight, after the laning phase), or nil.
function X.ConsiderFarCharge()
	local selfHp = Fu.GetHP(bot)
	local now = DotaTime()
	local saveTarget, saveAlly, saveState, saveTtd
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if
			Fu.IsValidHero(ally)
			and ally ~= bot
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(bot, ally) > ChargeRules.FAR_DIST
		then
			local enemiesThere = Fu.GetEnemiesNearLoc(ally:GetLocation(), 1200)
			local hitBy, target, targetScore = 0, nil, nil
			-- #136 game 106: the attackers' estimated damage (ChargeRules.BurstTtd, read with 3+ on the ally)
			local burstDamage = 0
			-- #136 game 107: the enemy heroes there not hitting the ally (fightBurst counts them in a team fight)
			local others = {}
			for _, enemyHero in pairs(enemiesThere) do
				local hits = enemyHero:GetAttackTarget() == ally or ally:WasRecentlyDamagedByHero(enemyHero, 1.5)
				if hits then
					hitBy = hitBy + 1
					if enemyHero:CanBeSeen() then
						burstDamage = burstDamage
							+ (
								enemyHero:GetEstimatedDamageToTarget(
									true,
									ally,
									ChargeRules.BURST_WINDOW,
									DAMAGE_TYPE_ALL
								) or 0
							)
					end
				else
					others[#others + 1] = enemyHero
				end
				if canChargeHero(enemyHero) then
					local score = ChargeRules.TargetScore({
						hp = Fu.GetHP(enemyHero),
						core = Fu.IsCore(enemyHero),
						hitsAlly = hits,
						distToSpot = GetUnitToUnitDistance(enemyHero, ally),
					})
					if targetScore == nil or score > targetScore then
						target, targetScore = enemyHero, score
					end
				end
			end
			-- nobody hits the ally: no gank, nothing to check or log
			if hitBy > 0 then
				local samples = allyHpSamples[ally:GetPlayerID()] or {}
				-- counted at the landing (worse of target and ally; same as the running re-check; #136 game 109)
				local landAllies, landEnemies = chargeLandingCounts((target or ally):GetLocation(), ally:GetLocation())
				local s = {
					kind = "save",
					selfHp = selfHp,
					retreating = isRetreating,
					dist = target ~= nil and GetUnitToUnitDistance(bot, target) or 0,
					allies = landAllies,
					enemies = landEnemies,
					hitBy = hitBy,
					allyHp = ally:GetHealth(),
					allyHpRatio = Fu.GetHP(ally),
					lossRate = ChargeRules.LossRate(samples, now, ally:GetHealth()),
				}
				-- #136 game 107 t=375 / game 110: hit-low (ChargeRules); one hit window with the line's hit=
				readHitRecent(s)
				s.burstTtd = ChargeRules.BurstTtd(ally:GetHealth(), fightBurst(s, ally, others, burstDamage))
				s.eta, s.ms, s.bonus = chargeEta(s.dist)
				local why
				if target == nil then
					why = "no-target"
				else
					s.tower = standingEnemyTowerAt(target:GetLocation()) ~= nil
					s.hit, s.away = escapeState(target)
					why = startGateWhy(s, target:GetLocation())
				end
				if why ~= nil then
					logFarSkip(why, "save", ally, target, s)
				else
					-- several ganked allies: the one that dies first (and still lives until he lands)
					local ttd = ChargeRules.TimeToDie(s.allyHp, s.lossRate)
					if saveTtd == nil or ttd < saveTtd then
						saveTarget, saveAlly, saveState, saveTtd = target, ally, s, ttd
					end
				end
			end
		end
	end
	if saveTarget ~= nil then
		logFarCharge("save", saveAlly, saveTarget, saveState, saveTtd)
		return saveTarget
	end
	if Fu.IsInLaningPhase() then
		return nil
	end
	local fightLocation = Fu.GetTeamFightLocation(bot)
	if
		fightLocation == nil
		or GetUnitToLocationDistance(bot, fightLocation) <= ChargeRules.FAR_DIST
		or Fu.IsLocationInChrono(fightLocation)
	then
		return nil
	end
	local enemiesThere = Fu.GetEnemiesNearLoc(fightLocation, 1400)
	local target, targetScore = nil, nil
	for _, enemyHero in pairs(enemiesThere) do
		if canChargeHero(enemyHero) then
			local score = ChargeRules.TargetScore({
				hp = Fu.GetHP(enemyHero),
				core = Fu.IsCore(enemyHero),
				distToSpot = GetUnitToLocationDistance(enemyHero, fightLocation),
			})
			if targetScore == nil or score > targetScore then
				target, targetScore = enemyHero, score
			end
		end
	end
	local s = {
		kind = "fight",
		selfHp = selfHp,
		retreating = isRetreating,
		dist = target ~= nil and GetUnitToUnitDistance(bot, target) or 0,
	}
	-- counted at the landing (the target), as the running re-check counts (game 100 t=755)
	s.allies, s.enemies = chargeLandingCounts(target ~= nil and target:GetLocation() or fightLocation, nil)
	s.eta, s.ms, s.bonus = chargeEta(s.dist)
	local why
	if target == nil then
		why = "no-target"
	else
		s.tower = standingEnemyTowerAt(target:GetLocation()) ~= nil
		s.hit, s.away = escapeState(target)
		why = startGateWhy(s, target:GetLocation())
	end
	if why ~= nil then
		logFarSkip(why, "fight", nil, target, s)
		return nil
	end
	logFarCharge("fight", nil, target, s, nil)
	return target
end
-- #47 game 100: the engage and ally's-target charges (the target in sight) had no landing check and no log: 11 of
-- his 18 charges ([SHy-HUNT] start spell=charge) had no charge line, 3 ended in his death within 4-5s (t=1179 on
-- Lina into 3-4 heroes, t=1515 on Dark Willow into three, t=1710 on Earth Spirit). Now the far fight charge's HP,
-- retreat, outnumbered and tower rules (ChargeRules.ChargeSkipWhy with a NEAR_KINDS kind), counted at the target
-- like the running re-check. A charge that goes gets the far charge's trace too: charge-land, and the cancel while
-- he is 600+ from the target. [SHy-SB] charge why=engage|ally-target, charge-skip kind=engage|ally-target.
function X.NearChargeAllowed(kind, target, ally)
	local targetLoc = target:GetLocation()
	local s = {
		kind = kind,
		selfHp = Fu.GetHP(bot),
		retreating = isRetreating,
		dist = GetUnitToUnitDistance(bot, target),
	}
	-- ally-target: worse of target and the ally's spot (same as save/peel); engage: target only
	local allyLoc = kind == "ally-target" and ally ~= nil and ally:GetLocation() or nil
	s.allies, s.enemies = chargeLandingCounts(targetLoc, allyLoc)
	s.eta, s.ms, s.bonus = chargeEta(s.dist)
	s.tower = standingEnemyTowerAt(targetLoc) ~= nil
	s.hit, s.away = escapeState(target)
	-- #136 game 102 12:10: no engage charge under 0.65 HP while hit in the last 2s (ChargeRules: why=hit-low)
	readHitRecent(s)
	local why = startGateWhy(s, targetLoc)
	if why ~= nil then
		logFarSkip(why, kind, ally, target, s)
		return false
	end
	logFarCharge(kind, ally, target, s, nil)
	return true
end
-- #136 game 102 (maintainer at 3:10: "spirit breaker don't charge enemy to save huskar when he's quite healthy"): an
-- ally ganked next to him. t=190-195: Dark Willow's Bramble Maze and Shadow Realm plus Sniper took Huskar, about 500
-- from him, from 0.76 to dead; he logged no charge (save is for allies 1600+ away, ally-target needs the ally
-- attacking, engage needs his own attack mode) until an engage charge at t=194. Now: every ally (any distance) whose
-- attackers include one 600-1600 from him (ChargeRules.PeelPick: the one hurting it most); the save's gank test
-- (him not counted), its danger test without the travel time (ttd within 5s, or under 50% while losing HP), and the
-- near charges' landing gates (his HP, retreat, outnumbered, tower) in ChargeRules.ChargeSkipWhy kind=peel. Several:
-- the ally that dies first. [SHy-SB] charge why=peel ... ttd= hitBy= allyHp=, charge-skip why= kind=peel.
function X.ConsiderPeelCharge()
	local now = DotaTime()
	local best, bestTtd = nil, nil
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			local candidates, hitBy = {}, 0
			-- #136 game 106: the attackers' estimated damage (ChargeRules.BurstTtd, read with 3+ on the ally)
			local burstDamage = 0
			-- #136 game 107: the enemy heroes near the ally not hitting it (fightBurst counts them in a team fight)
			local others = {}
			for _, enemyHero in pairs(Fu.GetEnemiesNearLoc(ally:GetLocation(), 1200)) do
				local hits = enemyHero:GetAttackTarget() == ally or ally:WasRecentlyDamagedByHero(enemyHero, 1.5)
				local damage = 0
				if hits then
					hitBy = hitBy + 1
					if enemyHero:CanBeSeen() then
						damage = enemyHero:GetEstimatedDamageToTarget(
							true,
							ally,
							ChargeRules.BURST_WINDOW,
							DAMAGE_TYPE_ALL
						) or 0
						burstDamage = burstDamage + damage
					end
				else
					others[#others + 1] = enemyHero
				end
				if canChargeHero(enemyHero) then
					candidates[#candidates + 1] = {
						hero = enemyHero,
						hits = hits,
						damage = damage,
						distToAlly = GetUnitToUnitDistance(enemyHero, ally),
						dist = GetUnitToUnitDistance(bot, enemyHero),
					}
				end
			end
			-- nobody hits the ally: no gank, nothing to check or log
			if hitBy > 0 then
				local index, pickWhy = ChargeRules.PeelPick(candidates)
				-- beyond 1600 only: the save rule's (logged there)
				if pickWhy ~= "far" and pickWhy ~= "no-target" then
					local target = index ~= nil and candidates[index].hero or nil
					local probe = target
					if probe == nil then
						-- only attackers under 600: the nearest of them, for the line and the counts
						for _, c in ipairs(candidates) do
							if probe == nil or c.dist < GetUnitToUnitDistance(bot, probe) then
								probe = c.hero
							end
						end
					end
					local s = {
						kind = "peel",
						selfHp = Fu.GetHP(bot),
						retreating = isRetreating,
						dist = GetUnitToUnitDistance(bot, probe),
						hitBy = hitBy,
						allyHp = ally:GetHealth(),
						allyHpRatio = Fu.GetHP(ally),
						lossRate = ChargeRules.LossRate(allyHpSamples[ally:GetPlayerID()] or {}, now, ally:GetHealth()),
					}
					-- #136 game 107 t=375 / game 110: hit-low (ChargeRules); one hit window with the line's hit=
					readHitRecent(s)
					s.burstTtd = ChargeRules.BurstTtd(ally:GetHealth(), fightBurst(s, ally, others, burstDamage))
					s.allies, s.enemies = chargeLandingCounts(probe:GetLocation(), ally:GetLocation())
					s.eta, s.ms, s.bonus = chargeEta(s.dist)
					s.tower = standingEnemyTowerAt(probe:GetLocation()) ~= nil
					s.hit, s.away = escapeState(probe)
					local why = startGateWhy(s, probe:GetLocation())
					if why ~= nil then
						logFarSkip(why, "peel", ally, probe, s)
					else
						local ttd = ChargeRules.TimeToDie(s.allyHp, s.lossRate)
						if bestTtd == nil or ttd < bestTtd then
							best, bestTtd = { ally = ally, target = target, s = s }, ttd
						end
					end
				end
			end
		end
	end
	if best == nil then
		return nil
	end
	logFarCharge("peel", best.ally, best.target, best.s, bestTtd)
	return best.target
end
-- The channel interrupt keeps its own gate; its charge is logged too (why=channel), so every charge at a hero has a
-- line. No trace: an interrupt is not cancelled on the way.
function X.LogChannelCharge(target)
	if DotaTime() - lastFarChargeLog < 3 then
		return
	end
	lastFarChargeLog = DotaTime()
	local allies, enemies = landingCounts(target:GetLocation())
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge why=channel ally=- target=%s ours=%d enemies=%d dist=%d hp=%.2f",
			DotaTime(),
			shortName(target),
			allies + 1,
			enemies,
			GetUnitToUnitDistance(bot, target),
			Fu.GetHP(bot)
		)
	)
end
-- #136 game 102: the creep and neutral charges printed no charge line (7 lane-creep charges and a kobold charge 10s
-- before the 22:41 death showed only charge-wait lines). Every charge at a creep, Roshan or a Tormentor now logs
-- [SHy-SB] t= spirit_breaker charge why=push|farm|escape|laning|roshan|tormentor target= dist= enemiesSeen=
-- enemyDist= hp= (at most once per 3s). A push or farm charge is skipped while an enemy hero was seen within 2000 of
-- him in the last 5s (ChargeRules.CreepChargeSkipWhy): charge-skip why=enemy-near kind=push|farm target= enemiesSeen=
-- enemyDist= hp= (at most once per 5s). enemiesSeen= counts the enemy heroes seen in that window within 2000;
-- enemyDist= the nearest one seen (-1: none).
local creepChargeLog = { at = -99, skipAt = -99 }
function X.SeenEnemyHeroesNear(radius, seconds)
	local count, nearest = 0, nil
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local last = info ~= nil and info[1] or nil
			if last ~= nil and last.location ~= nil and (last.time_since_seen or 99) <= seconds then
				local dist = GetUnitToLocationDistance(bot, last.location)
				if dist <= radius then
					count = count + 1
				end
				if nearest == nil or dist < nearest then
					nearest = dist
				end
			end
		end
	end
	return count, nearest
end
-- True to charge target (a creep, Roshan or a Tormentor) for kind; logs the charge or the skip. extra: more
-- key=value fields for the charge line (the escape charge's angle= eta= clear= ttd=), or nil.
function X.CreepCharge(kind, target, extra)
	if not Fu.IsValid(target) then
		return false
	end
	local now = DotaTime()
	local seen, seenDist = X.SeenEnemyHeroesNear(ChargeRules.CREEP_ENEMY_RADIUS, ChargeRules.CREEP_ENEMY_SEEN)
	local why = ChargeRules.CreepChargeSkipWhy(kind, seenDist)
	if why ~= nil then
		if now - creepChargeLog.skipAt >= 5 then
			creepChargeLog.skipAt = now
			print(
				string.format(
					"[SHy-SB] t=%.0f spirit_breaker charge-skip why=%s kind=%s target=%s enemiesSeen=%d enemyDist=%d hp=%.2f",
					now,
					why,
					kind,
					shortName(target),
					seen,
					math.floor(seenDist or -1),
					Fu.GetHP(bot)
				)
			)
		end
		return false
	end
	if now - creepChargeLog.at >= 3 then
		creepChargeLog.at = now
		print(
			string.format(
				"[SHy-SB] t=%.0f spirit_breaker charge why=%s target=%s dist=%d enemiesSeen=%d enemyDist=%d hp=%.2f%s",
				now,
				kind,
				shortName(target),
				GetUnitToUnitDistance(bot, target),
				seen,
				math.floor(seenDist or -1),
				Fu.GetHP(bot),
				extra ~= nil and (" " .. extra) or ""
			)
		)
	end
	chargeEnd.pickKind = kind
	return true
end
-- #136 game 103: the escape charge's target (ChargeRules.EscapePick): an enemy creep or neutral 1600+ away, clearly
-- nearer the escape spot than he is (an older review fix, kept), whose direction is within 60 degrees of the
-- way home, the quickest of those; none when he dies (his own HP loss) before the charge reaches it.
-- [SHy-SB] t= spirit_breaker charge why=escape ... angle= eta= clear= ttd=, or
-- [SHy-SB] t= spirit_breaker charge-skip kind=escape why=no-target|off-path|too-slow cands= clear= ttd= hp= (at most
-- once per 5s).
local escapeSkipLog = -99
function X.ConsiderEscapeCharge()
	local escape = Fu.GetEscapeLoc()
	local myLoc = bot:GetLocation()
	local myEscDist = GetUnitToLocationDistance(bot, escape)
	local me, home = { x = myLoc.x, y = myLoc.y }, { x = escape.x, y = escape.y }
	local units, candidates = {}, {}
	-- #136 game 110: the units dropped by distance (close) and by not leading home (back), for the skip line
	local dropped = { close = 0, back = 0 }
	for _, list in ipairs({ UNIT_LIST_ENEMY_CREEPS, UNIT_LIST_NEUTRAL_CREEPS }) do
		for _, creep in pairs(GetUnitList(list) or {}) do
			if Fu.IsValid(creep) then
				local dist = GetUnitToUnitDistance(creep, bot)
				local dropWhy =
					ChargeRules.EscapeCandidateWhy(dist, GetUnitToLocationDistance(creep, escape), myEscDist)
				if dropWhy ~= nil then
					dropped[dropWhy] = dropped[dropWhy] + 1
				else
					local loc = creep:GetLocation()
					units[#units + 1] = creep
					candidates[#candidates + 1] = {
						angle = ChargeRules.AngleFrom(me, home, { x = loc.x, y = loc.y }),
						eta = chargeEta(dist),
					}
				end
			end
		end
	end
	local now = DotaTime()
	local clear = chargeEta(ChargeRules.ESCAPE_CLEAR_DIST)
	local rate = ChargeRules.LossRate(selfHpSamples, now, bot:GetHealth())
	local ttd = ChargeRules.TimeToDie(bot:GetHealth(), rate)
	local pick, why = ChargeRules.EscapePick(candidates, clear, ttd)
	if pick == nil then
		if now - escapeSkipLog >= 5 then
			escapeSkipLog = now
			print(
				string.format(
					"[SHy-SB] t=%.0f spirit_breaker charge-skip kind=escape why=%s cands=%d close=%d back=%d clear=%.1f ttd=%.1f hp=%.2f",
					now,
					why or "-",
					#candidates,
					dropped.close,
					dropped.back,
					clear,
					math.min(ttd or 99, 99),
					Fu.GetHP(bot)
				)
			)
		end
		return nil
	end
	local target = units[pick]
	X.CreepCharge(
		"escape",
		target,
		string.format(
			"angle=%d eta=%.1f clear=%.1f ttd=%.1f",
			math.floor(candidates[pick].angle),
			candidates[pick].eta,
			clear,
			math.min(ttd or 99, 99)
		)
	)
	return target
end
-- #136 game 103: the charge order (castNow); X.ChargeEndTick reads what came of it.
function X.NoteChargeOrder(target)
	local state = chargeEnd
	state.orderedAt = DotaTime()
	state.orderMode = bot:GetActiveMode()
	state.target = target
	local trace = farChargeTrace
	state.kind = trace ~= nil and trace.target == target and trace.kind
		or state.pickKind
		or (Fu.IsValidHero(target) and "hero" or "-")
	state.phaseOrders, state.phaseFirst = 0, nil
	state.passed, state.cast, state.own = nil, nil, nil
end
local function selfState()
	if bot:IsRooted() then
		return "rooted"
	elseif bot:IsStunned() then
		return "stunned"
	elseif bot:IsHexed() then
		return "hexed"
	elseif bot:IsSilenced() then
		return "silenced"
	end
	return "ok"
end
local function actionType()
	local ok, action = pcall(bot.GetCurrentActionType, bot)
	return ok and tostring(action) or "?"
end
-- Every think, before ChargeLockTick. Once per charge, on the think the charge modifier is gone:
-- [SHy-SB] t= spirit_breaker charge-end-read kind= target= took= targetDist= mode= lastMode= action= lastAction= cd=
-- blocked= passed= cast= own= self= (mode / action now, lastMode / lastAction on the last think with the modifier;
-- cd= the charge's cooldown left; passed= the last move or attack order that got through the lock, cast= the last
-- cast order during the charge, own= this file's own stop: escape-safe, or the long charge's cancel).
-- Once per order that never started a charge, 1s after it:
-- [SHy-SB] t= spirit_breaker charge-nostart kind= target= orderMode= mode= action= active= phase= cd= mana= cost=
-- seen= realm= targetDist= self= phaseOrders= first= (phaseOrders: orders our scripts gave between the charge order
-- and its start, first= the first one as method@mode; Valve's own modes' orders are not seen; active= the ability he
-- is using, phase= the charge's cast point still running, realm= the target in Shadow Realm).
function X.ChargeEndTick()
	local state = chargeEnd
	local now = DotaTime()
	if bot:HasModifier(CHARGE_MODIFIER) then
		if not state.charging then
			state.charging, state.since = true, now
			state.orderedAt = nil
		end
		state.lastMode = bot:GetActiveMode()
		state.lastAction = actionType()
		return
	end
	if state.charging then
		state.charging = false
		-- read by X.ConsiderBulldoze: no chase Bulldoze in the bash right after a charge at an enemy hero
		state.endedAt = now
		state.endedOnHero = bot.chargeRetreat ~= true
			and Fu.IsValidHero(state.target)
			and state.target:GetTeam() ~= bot:GetTeam()
		X.ChargeLogCall(X.LogChargeEnd, now, "charge-end-read")
		state.passed, state.cast, state.own, state.target, state.since = nil, nil, nil, nil, nil
		return
	end
	if state.orderedAt ~= nil and now - state.orderedAt >= 1 then
		X.ChargeLogCall(X.LogChargeNoStart, now, "charge-nostart")
		state.orderedAt, state.target = nil, nil
	end
end
-- A log call; an error prints [SHy-ERROR] t= spirit_breaker <what> <error> (the first 3 per game).
local chargeLogErrors = 0
function X.ChargeLogCall(fn, now, what)
	local ok, err = pcall(fn, now)
	if not ok and chargeLogErrors < 3 then
		chargeLogErrors = chargeLogErrors + 1
		print(string.format("[SHy-ERROR] t=%.0f spirit_breaker %s %s", now, what, tostring(err)))
	end
end
local function targetRead(target)
	if target == nil or target:IsNull() then
		return "gone", -1
	end
	if not target:IsAlive() then
		return "dead", -1
	end
	if not target:CanBeSeen() then
		return "unseen", -1
	end
	return "ok", GetUnitToUnitDistance(bot, target)
end
function X.LogChargeEnd(now)
	local state = chargeEnd
	local _, targetDist = targetRead(state.target)
	local own = state.own
	local trace = farChargeTrace
	if own == nil and trace ~= nil and trace.target == state.target and trace.cancelWhy ~= nil then
		own = "cancel:" .. trace.cancelWhy
	end
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-end-read kind=%s target=%s took=%.1f targetDist=%d mode=%d lastMode=%s action=%s lastAction=%s cd=%.1f blocked=%d passed=%s cast=%s own=%s self=%s",
			now,
			state.kind or "-",
			shortName(state.target ~= nil and not state.target:IsNull() and state.target or nil),
			now - (state.since or now),
			math.floor(targetDist),
			bot:GetActiveMode(),
			tostring(state.lastMode or "-"),
			actionType(),
			tostring(state.lastAction or "-"),
			chargeOfDarknessAbility:GetCooldownTimeRemaining(),
			chargeLock.blocked,
			state.passed or "-",
			state.cast or "-",
			own or "-",
			selfState()
		)
	)
end
function X.LogChargeNoStart(now)
	local state = chargeEnd
	local seen, targetDist = targetRead(state.target)
	local okActive, active = pcall(bot.GetCurrentActiveAbility, bot)
	local activeName = "-"
	if okActive and active ~= nil and not active:IsNull() then
		activeName = active:GetName()
	end
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-nostart kind=%s target=%s orderMode=%s mode=%d action=%s active=%s phase=%s cd=%.1f mana=%d cost=%d seen=%s realm=%s targetDist=%d self=%s phaseOrders=%d first=%s",
			now,
			state.kind or "-",
			shortName(state.target ~= nil and not state.target:IsNull() and state.target or nil),
			tostring(state.orderMode or "-"),
			bot:GetActiveMode(),
			actionType(),
			activeName,
			tostring(chargeOfDarknessAbility:IsInAbilityPhase()),
			chargeOfDarknessAbility:GetCooldownTimeRemaining(),
			math.floor(bot:GetMana()),
			math.floor(chargeOfDarknessAbility:GetManaCost() or 0),
			seen,
			X.ChargeUntargetable(state.target) and "yes" or "no",
			math.floor(targetDist),
			selfState(),
			state.phaseOrders,
			state.phaseFirst or "-"
		)
	)
end
-- The outpost hold before the charge (#136, game 101): 6 of 15 charges broke 0.2-0.3s after they started, all in
-- Valve's attack (mode 2) or roam (3) mode, with cancel=none blocked=0 (charge-land, t=127, 988, 1244, 1320, 1870,
-- 1933). Those Thinks are the engine's, so their orders never pass this file's charge lock. Every charge cast in the
-- outpost mode (26, the cast hold) ran to the end. The outpost mode's own hold takes over only at its next desire read
-- (about 3 a second), after the charge had already broken. So, as hero_puck.lua asks for Phase Shift's hold: ask
-- first (bot._chargeHoldAskUntil, read by heroSpecificDesire in mode_outpost_generic.lua), and cast once the outpost
-- mode is active. When another mode still has him after CHARGE_ASK_WAIT, a near charge or his escape goes out anyway
-- (the old behaviour); a far one is dropped (#136 game 102).
-- [SHy-SB] t= spirit_breaker charge-wait why=mode|held|timeout|timeout-drop|dropped|stale mode= target= waited=: mode
-- once per ask, then one of held (cast in the outpost mode), timeout (cast in another mode: a near target or his
-- escape), timeout-drop (another mode kept him and the target is over 2000 away: not cast), dropped (the target is
-- gone or the charge is not castable) or stale (no think for a while).
local CHARGE_ASK_WAIT = 1.0
-- A timed-out ask whose target is farther than this is dropped, not cast (#136 game 102); after a drop no new ask
-- (except the escape charge) for CHARGE_DROP_BACKOFF seconds, so the rule does not re-ask every second. Judgement
-- values.
local CHARGE_TIMEOUT_DROP_DIST = 2000
local CHARGE_DROP_BACKOFF = 3
local outpostMode = BOT_MODE_OUTPOST or 26
local function shortUnitName(unit)
	if unit == nil or unit:IsNull() then
		return "-"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
function X.LogChargeWait(why, target, waited)
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-wait why=%s mode=%d target=%s waited=%.2f",
			DotaTime(),
			why,
			bot:GetActiveMode(),
			shortUnitName(target),
			waited or 0
		)
	)
end
-- A new ask (the charge rule said yes this think). The target and whether it is the escape charge are kept: the rule
-- is not asked again until the ask ends. True: the outpost mode has him already, cast now.
function X.ChargeAskStart(target)
	local now = DotaTime()
	bot._chargeHoldAskAt = now
	bot._chargeHoldAskUntil = now + CHARGE_ASK_WAIT
	bot._chargeAskTarget = target
	bot._chargeAskRetreat = bot.chargeRetreat == true
	bot._chargeAskGate, bot._chargeAskGateCount = nil, 0
	if bot:GetActiveMode() == outpostMode then
		return true
	end
	X.LogChargeWait("mode", target, 0)
	return false
end
-- One think of a running ask: "held" (the outpost mode has him: cast), "timeout" (another mode kept him for
-- CHARGE_ASK_WAIT: cast anyway), "timeout-drop" (the same, but the target is over CHARGE_TIMEOUT_DROP_DIST away and
-- it is not his escape: drop it), "stale" (no think for a while, e.g. a stun: drop it) or "wait".
function X.ChargeAskStep()
	local now = DotaTime()
	local waited = now - bot._chargeHoldAskAt
	if waited > CHARGE_ASK_WAIT + 0.5 then
		return "stale"
	end
	if bot:GetActiveMode() == outpostMode then
		X.LogChargeWait("held", bot._chargeAskTarget, waited)
		return "held"
	end
	if now >= (bot._chargeHoldAskUntil or now) then
		-- #136 game 102 t=1018: a save charge 4015 away timed out in Valve's roam mode and broke at once (took=0.0
		-- targetDist=3710). A far charge cast in the mode that kept him breaks: dropped (EndChargeAsk logs
		-- why=timeout-drop with the target). His escape charge goes anyway (the retreat mode is ours: the charge lock
		-- keeps it), and so does a near one (it lands before another order can break it).
		local target = bot._chargeAskTarget
		if
			not bot._chargeAskRetreat
			and target ~= nil
			and not target:IsNull()
			and GetUnitToUnitDistance(bot, target) > CHARGE_TIMEOUT_DROP_DIST
		then
			return "timeout-drop"
		end
		X.LogChargeWait("timeout", target, waited)
		return "timeout"
	end
	return "wait"
end
-- The target asked for, while it is alive and in sight; else nil (the ask is dropped).
function X.ChargeAskTarget()
	local asked = bot._chargeAskTarget
	if asked ~= nil and Fu.IsValid(asked) and asked:CanBeSeen() and not X.ChargeUntargetable(asked) then
		return asked
	end
	return nil
end
-- The ask ends: cast (the hold stays 0.5s, and X.ChargePendingTick keeps it until the charge shows), or
-- dropped (the hold ends now). The charge trace (charge-land took=) counts from the cast, not the ask.
function X.EndChargeAsk(why, target)
	local askAt = bot._chargeHoldAskAt
	local asked = bot._chargeAskTarget
	local gate, gateCount = bot._chargeAskGate, bot._chargeAskGateCount or 0
	bot._chargeHoldAskAt = nil
	bot._chargeAskTarget = nil
	bot._chargeAskRetreat = nil
	bot._chargeAskGate, bot._chargeAskGateCount = nil, 0
	if (why == "stale" or why == "dropped") and askAt ~= nil then
		X.LogChargeAskNoStart(why, asked, gate, gateCount, DotaTime() - askAt)
		-- no charge-land line for a charge never cast (game 105 t=1921: charge-land started=0 for an ask that was
		-- never ordered)
		if farChargeTrace ~= nil and farChargeTrace.target == asked and farChargeTrace.started == nil then
			farChargeTrace = nil
		end
	end
	if why == "cast" then
		bot._chargeHoldAskUntil = DotaTime() + 0.5
		if farChargeTrace ~= nil and farChargeTrace.target == target and farChargeTrace.started == nil then
			farChargeTrace.ordered = DotaTime()
		end
		return
	end
	bot._chargeHoldAskUntil = nil
	if why == "timeout-drop" then
		bot._chargeAskOffUntil = DotaTime() + CHARGE_DROP_BACKOFF
		-- no charge-land line for a charge never cast (the trace of the dropped decision)
		if farChargeTrace ~= nil and farChargeTrace.target == asked and farChargeTrace.started == nil then
			farChargeTrace = nil
		end
	end
	if askAt ~= nil then
		-- the asked target only on a timeout-drop (dropped / stale: it may be gone)
		X.LogChargeWait(why, why == "timeout-drop" and asked or nil, DotaTime() - askAt)
	end
end
-- #136 game 105 32:00 (item 43): an engage charge at Lina was asked (charge-wait why=mode) and never ordered: no
-- pending, retry or nostart line followed, only charge-wait why=stale 2.9s later, while charge-land read self=ok in
-- the hold mode. A think of the hero script that returns before X.ChargeAskStep while an ask is open now records the
-- gate that returned (the last one, and how many thinks): cant-use:<why> (Fu.CanNotUseAbility: stunned, hexed,
-- silenced, queued, casting, channeling, invulnerable, other), charging (the charge modifier or its cast point),
-- pending (a charge order pending), bulldoze-incoming (the Bulldoze cast before a disable). An ask that ends stale or
-- dropped prints, once:
-- [SHy-SB] t= spirit_breaker charge-nostart stage=ask why=<gate>|no-gate|target-lost|not-castable end=stale|dropped
-- kind= target= orderMode=- realm= waited= swallowed= self=
function X.NoteChargeAskGate(gate)
	if bot._chargeHoldAskAt == nil then
		return
	end
	if gate == "cant-use" then
		gate = "cant-use:" .. X.CanNotUseWhy()
	end
	bot._chargeAskGate = gate
	bot._chargeAskGateCount = (bot._chargeAskGateCount or 0) + 1
end
-- Which part of Fu.CanNotUseAbility holds him (bots/lib/general_utils/hero_state.lua), for the line above.
function X.CanNotUseWhy()
	if bot:IsStunned() then
		return "stunned"
	elseif bot:IsHexed() then
		return "hexed"
	elseif bot:IsSilenced() then
		return "silenced"
	elseif bot:IsChanneling() then
		return "channeling"
	elseif bot:IsCastingAbility() or bot:IsUsingAbility() then
		return "casting"
	elseif Fu.HasQueuedAction(bot) then
		return "queued"
	elseif bot:IsInvulnerable() then
		return "invulnerable"
	end
	return "other"
end
function X.LogChargeAskNoStart(endWhy, asked, gate, gateCount, waited)
	local why = gate or "no-gate"
	if endWhy == "dropped" then
		why = chargeOfDarknessAbility:IsFullyCastable() and "target-lost" or "not-castable"
	end
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-nostart stage=ask why=%s end=%s kind=%s target=%s orderMode=- realm=%s waited=%.2f swallowed=%d self=%s",
			DotaTime(),
			why,
			endWhy,
			farChargeTrace ~= nil and farChargeTrace.target == asked and farChargeTrace.kind or "-",
			shortUnitName(asked),
			X.ChargeUntargetable(asked) and "yes" or "no",
			waited,
			gateCount,
			selfState()
		)
	)
end
-- #136 game 104 t=1552: a charge ordered in the outpost hold never started (charge-nostart orderMode=26 mode=2
-- phaseOrders=0): no order of ours came between, the 0.5s hold ran out, Valve's attack mode took him, and the charge
-- went only on a new ask 1s later. A charge order now stays pending (bot._chargeCastPending) until the charge
-- modifier shows: the hold is kept, no other spell of this file is ordered, and the order is given once more after
-- CHARGE_RETRY_AFTER. CHARGE_PENDING_CAP ends it (then the hold ends and another mode may take him). Judgement values.
-- [SHy-SB] t= spirit_breaker charge-retry target= waited= mode= action= phase= (once per charge order)
-- [SHy-SB] t= spirit_breaker charge-pending-end why=started|cooldown|not-castable|cap|target-lost waited= retried=
-- target= (once per charge order)
local CHARGE_RETRY_AFTER = 0.3
local CHARGE_PENDING_CAP = 1.2
function X.EndChargePending(why)
	local pending = bot._chargeCastPending
	bot._chargeCastPending = nil
	if pending == nil then
		return
	end
	-- a running ask owns the hold; else the hold ends here (while charging the outpost mode's 1.2 hold takes over)
	if bot._chargeHoldAskAt == nil then
		bot._chargeHoldAskUntil = nil
	end
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-pending-end why=%s waited=%.2f retried=%s target=%s",
			DotaTime(),
			why,
			DotaTime() - pending.at,
			tostring(pending.retried),
			shortUnitName(pending.target)
		)
	)
end
-- Every think, before the ability gate (Fu.CanNotUseAbility is true while he casts): the pending order ends when the
-- charge shows (started), when the charge is not castable outside its cast point (cooldown: it went and ended
-- between thinks; not-castable), when the target is lost, or after CHARGE_PENDING_CAP; else the hold is kept.
function X.ChargePendingWatch()
	local pending = bot._chargeCastPending
	if pending == nil then
		return
	end
	if bot:HasModifier(CHARGE_MODIFIER) then
		X.EndChargePending("started")
		return
	end
	local now = DotaTime()
	if now - pending.at > CHARGE_PENDING_CAP then
		X.EndChargePending("cap")
		return
	end
	if not chargeOfDarknessAbility:IsInAbilityPhase() then
		if not chargeOfDarknessAbility:IsFullyCastable() then
			X.EndChargePending(chargeOfDarknessAbility:GetCooldownTimeRemaining() > 0 and "cooldown" or "not-castable")
			return
		end
		local target = pending.target
		if not Fu.IsValid(target) or not target:CanBeSeen() or X.ChargeUntargetable(target) then
			X.EndChargePending("target-lost")
			return
		end
	end
	bot._chargeHoldAskUntil = math.max(bot._chargeHoldAskUntil or now, now + 0.3)
end
-- After the ability gate, on a think with a pending order and no charge or cast point (those return earlier): the
-- order once more after CHARGE_RETRY_AFTER. True while an order is pending: this think gives no other order.
function X.ChargePendingTick()
	local pending = bot._chargeCastPending
	if pending == nil then
		return false
	end
	local now = DotaTime()
	local waited = now - pending.at
	if not pending.retried and waited >= CHARGE_RETRY_AFTER then
		pending.retried = true
		print(
			string.format(
				"[SHy-SB] t=%.0f spirit_breaker charge-retry target=%s waited=%.2f mode=%d action=%s phase=%s",
				now,
				shortUnitName(pending.target),
				waited,
				bot:GetActiveMode(),
				actionType(),
				tostring(chargeOfDarknessAbility:IsInAbilityPhase())
			)
		)
		bot:Action_UseAbilityOnEntity(chargeOfDarknessAbility, pending.target)
	end
	return true
end
-- #136 game 102 (maintainer at 6:00: "do spirit breaker use bulldoze when disabled? it should use same rule for
-- self-dispel for debuff like lotus (before stun/slow/root)"). Bulldoze is status resistance plus speed, not a
-- dispel (bots/lib/systems/bulldoze_rules.lua has the datafeed values), so it goes out before the disable lands.
-- Enemy disable casts with a location (Bramble Maze, Light Strike Array, ...) from the shared cast callback
-- (enemy_spell_tracker.lua AddCastListener; the callback reported Bramble Maze in time in games 101 and 102:
-- [SHy-BRAMBLE] rooted age=0.5..0.9), kept 2s. Installed once per bot.
local bulldozeState = {
	casts = {},
	lastAt = nil,
	pending = nil,
	missLog = -99,
	disabled = nil,
	disabledLog = -99,
	errors = {},
	errorCount = 0,
}
do
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		EnemySpells.AddCastListener(function(cast)
			if type(cast) ~= "table" or cast.location == nil or cast.team == nil or cast.team == GetTeam() then
				return
			end
			-- #136 game 110: an enemy Bramble Maze's spot for the charge's start gates (ChargeRules.InFreshMaze)
			if cast.spell == "dark_willow_bramble_maze" then
				X.NoteEnemyMaze(cast.location)
			end
			if not BulldozeRules.ZoneReaches(cast.spell, 0, 0) then
				return
			end
			local now = DotaTime()
			local kept = {}
			for _, old in ipairs(bulldozeState.casts) do
				if now - old.at <= 2 then
					kept[#kept + 1] = old
				end
			end
			kept[#kept + 1] = { at = now, spell = cast.spell, location = cast.location }
			bulldozeState.casts = kept
		end)
	end
end
local function shortSpell(name)
	return name ~= nil and name or "-"
end
-- A Bulldoze order. The line comes once the cast is seen (X.BulldozeResultTick): an order replaced in the same think
-- or refused prints a miss instead, so a bulldoze line always means a real cast.
function X.CastBulldoze(why, spell, tti, extra)
	bot:Action_UseAbility(bulldozeAbility)
	if bulldozeState.pending == nil then
		bulldozeState.pending = {
			at = DotaTime(),
			why = why,
			spell = spell,
			tti = tti,
			hp = Fu.GetHP(bot),
			enemies = nearbyEnemies ~= nil and #nearbyEnemies or 0,
			charging = bot:HasModifier(CHARGE_MODIFIER),
			extra = extra,
		}
	end
end
-- Every think, before the gates: [SHy-SB] t= spirit_breaker bulldoze why=incoming|retreat|chase spell= tti=
-- hp= enemies= once the ability is on cooldown after an order (the cast went out), or bulldoze-miss why= spell= when
-- it is still castable 0.5s after the order (at most every 10s). Bulldoze's 16-22s cooldown keeps the lines rare.
function X.BulldozeResultTick()
	local pending = bulldozeState.pending
	if pending == nil then
		return
	end
	local now = DotaTime()
	if bulldozeAbility:GetCooldownTimeRemaining() > 0 then
		bulldozeState.pending = nil
		bulldozeState.lastAt = now
		print(
			string.format(
				"[SHy-SB] t=%.0f spirit_breaker bulldoze why=%s spell=%s tti=%.2f hp=%.2f enemies=%d took=%.2f charging=%s%s",
				pending.at,
				pending.why,
				shortSpell(pending.spell),
				pending.tti or -1,
				pending.hp,
				pending.enemies,
				now - pending.at,
				pending.charging and "yes" or "no",
				pending.extra ~= nil and (" " .. pending.extra) or ""
			)
		)
		return
	end
	if now - pending.at < 0.5 then
		return
	end
	bulldozeState.pending = nil
	if now - bulldozeState.missLog < 10 then
		return
	end
	bulldozeState.missLog = now
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker bulldoze-miss why=%s spell=%s castable=%s stunned=%s",
			now,
			pending.why,
			shortSpell(pending.spell),
			tostring(bulldozeAbility:IsFullyCastable()),
			tostring(bot:IsStunned())
		)
	)
end
-- The effect: [SHy-SB] t= spirit_breaker disabled kind=stun|root|hex bulldoze=on|off castAgo= hp=, once when a
-- disable starts (at most every 2s). bulldoze=on: a Bulldoze cast (seen by X.BulldozeResultTick) within its duration
-- (7s, datafeed). The share of disables that land with it on is the measure. A stun or hex shows only when the item
-- think reaches the hero script during it (it has early returns before SkillsComplement); a root does.
function X.TraceDisabled()
	local kind = nil
	if bot:IsStunned() then
		kind = "stun"
	elseif bot:IsHexed() then
		kind = "hex"
	elseif bot:IsRooted() then
		kind = "root"
	end
	local previous = bulldozeState.disabled
	bulldozeState.disabled = kind
	if kind == nil or kind == previous or not bulldozeAbility:IsTrained() then
		return
	end
	local now = DotaTime()
	if now - bulldozeState.disabledLog < 2 then
		return
	end
	bulldozeState.disabledLog = now
	local duration = bulldozeAbility:GetSpecialValueFloat("duration")
	if duration == nil or duration <= 0 then
		duration = 7
	end
	-- lastAt: the cast seen by X.BulldozeResultTick (not just ordered)
	local castAgo = bulldozeState.lastAt ~= nil and now - bulldozeState.lastAt or -1
	local on = castAgo >= 0 and castAgo <= duration
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker disabled kind=%s bulldoze=%s castAgo=%.1f hp=%.2f",
			now,
			kind,
			on and "on" or "off",
			castAgo,
			Fu.GetHP(bot)
		)
	)
end
-- A disable about to land on him: why ("incoming"), the spell and the seconds to impact (-1: a cast seen, no
-- projectile), or nil. The reads the dodge items use (#134), with Bulldoze's cast point 0 and a disable filter
-- (BulldozeRules.IsDisable), so a nuke or a buff never takes the cooldown: a zone cast at his feet, a tracking
-- projectile, a linear skillshot, a unit-target or point spell being cast at him.
function X.ConsiderBulldozeIncoming(enemies)
	enemies = enemies or nearbyEnemies
	if not bulldozeAbility:IsTrained() or not bulldozeAbility:IsFullyCastable() or bot:IsStunned() or bot:IsHexed() then
		return nil
	end
	local now = DotaTime()
	for _, cast in ipairs(bulldozeState.casts) do
		local dist = GetUnitToLocationDistance(bot, cast.location)
		if BulldozeRules.ZoneReaches(cast.spell, now - cast.at, dist) then
			return "incoming", cast.spell, -1
		end
	end
	if enemies == nil or #enemies == 0 then
		return nil
	end
	local ok, found, foundTti = pcall(function()
		local tti = nil
		local projectile = Fu.FindNotAttackProjectileIncoming(bot, 2000, function(candidate)
			local name = candidate.ability ~= nil and candidate.ability:GetName() or nil
			if not BulldozeRules.IsDisable(name, name ~= nil and Fu.IsStunProjectileSpell(name)) then
				return false
			end
			local _, candidateTti = Fu.TrackingProjectileWindow(bot, candidate, 0)
			if BulldozeRules.InTime(candidateTti) then
				tti = candidateTti
				return true
			end
			return false
		end)
		if projectile ~= nil then
			return projectile.ability:GetName(), tti
		end
		local threat = Fu.FindLinearProjectileIncoming(bot, 0, "blink")
		if threat ~= nil and BulldozeRules.IsDisable(threat.name, false) and BulldozeRules.InTime(threat.tti) then
			return threat.name, threat.tti
		end
		local caster, ability = Fu.FindWillBeCastUnitTargetSpell(bot, 1200)
		if
			ability ~= nil and BulldozeRules.IsDisable(ability:GetName(), Fu.IsStunProjectileSpell(ability:GetName()))
		then
			return ability:GetName(), -1
		end
		-- a point or no-target spell (an Axe Call, a Hoof Stomp) facing him: only from a caster within the BKB
		-- dodge's 600 (ability_item_usage_generic.lua: closeEnemyCount), not from across the lane
		caster, ability = Fu.FindWillBeCastPointSpell(bot, 600)
		if
			ability ~= nil
			and caster ~= nil
			and GetUnitToUnitDistance(caster, bot) <= 600
			and BulldozeRules.IsDisable(ability:GetName(), false)
		then
			return ability:GetName(), -1
		end
		return nil
	end)
	if not ok then
		-- [SHy-ERROR]: the first 3 distinct reader errors, so "no disable came" and "the reader throws" differ
		local key = tostring(found)
		if not bulldozeState.errors[key] and bulldozeState.errorCount < 3 then
			bulldozeState.errors[key] = true
			bulldozeState.errorCount = bulldozeState.errorCount + 1
			print(string.format("[SHy-ERROR] t=%.1f spirit_breaker bulldoze-incoming %s", DotaTime(), key))
		end
		return nil
	end
	if found ~= nil then
		return "incoming", found, foundTti
	end
	return nil
end
-- During a charge (#136 game 102), every think: Bulldoze against an incoming disable (X.ConsiderBulldozeIncoming,
-- [SHy-SB] bulldoze why=incoming ... charging=yes), else Shadow Walk (Silver Edge first, else Shadow Blade) on the
-- way in to a hero (ChargeRules.ChargeItemWhyNot: more than 2s left and another enemy hero within 1200 of the path
-- or the target), once per charge. True when it gave an order.
-- [SHy-SB] t= spirit_breaker charge-item item= left= enemiesNearPath= target= kind=
local chargeItemState = { target = nil, at = -99 }
function X.ChargeTick()
	if bot:IsStunned() or bot:IsHexed() then
		return false
	end
	local enemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	if not bot:IsSilenced() then
		local why, spell, tti = X.ConsiderBulldozeIncoming(enemies)
		if why ~= nil then
			X.CastBulldoze(why, spell, tti)
			return true
		end
	end
	local target = bot._chargeTarget
	if
		bot:IsMuted()
		or bot:IsInvisible()
		or bot:HasModifier("modifier_item_dustofappearance")
		or not Fu.IsValidHero(target)
		or target:IsIllusion()
	then
		return false
	end
	-- once per charge: the same target within a charge's longest run (about 20s) is the same charge
	if chargeItemState.target == target and DotaTime() - chargeItemState.at < 20 then
		return false
	end
	local item = Fu.IsItemAvailable("item_silver_edge")
	if item == nil or not item:IsFullyCastable() then
		item = Fu.IsItemAvailable("item_invis_sword")
	end
	if item == nil or not item:IsFullyCastable() or not X.CHARGE_CASTS[item:GetName()] then
		return false
	end
	local myLoc, targetLoc = bot:GetLocation(), target:GetLocation()
	local me, there = { x = myLoc.x, y = myLoc.y }, { x = targetLoc.x, y = targetLoc.y }
	local nearPath = 0
	for _, enemyHero in pairs(Fu.GetRealEnemyHeroes()) do
		if enemyHero ~= target then
			local loc = enemyHero:GetLocation()
			local p = { x = loc.x, y = loc.y }
			if
				ChargeRules.DistToPath(me, there, p) <= ChargeRules.CHARGE_ITEM_RADIUS
				or GetUnitToUnitDistance(enemyHero, target) <= ChargeRules.CHARGE_ITEM_RADIUS
			then
				nearPath = nearPath + 1
			end
		end
	end
	local left = GetUnitToUnitDistance(bot, target) / math.max(bot:GetCurrentMovementSpeed(), 1)
	if ChargeRules.ChargeItemWhyNot(left, nearPath) ~= nil then
		return false
	end
	chargeItemState.target, chargeItemState.at = target, DotaTime()
	bot:Action_UseAbility(item)
	local trace = farChargeTrace
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker charge-item item=%s left=%.1f enemiesNearPath=%d target=%s kind=%s",
			DotaTime(),
			(string.gsub(item:GetName(), "^item_", "")),
			left,
			nearPath,
			shortName(target),
			trace ~= nil and trace.target == target and trace.kind or "-"
		)
	)
	return true
end
-- #136 game 103, maintainer: "no need to activate bulldoze upon arrival. use it when chasing or almost being
-- disabled". The chase cast (BulldozeRules.ChaseWhyNot): on foot (not charging), in an attack or team-roam mode or
-- going on someone, after an enemy hero outside his attack range + 100 and within 1200 that gets away (the distance
-- grew over the last 0.5s) or is at least as fast as him, at 0.3+ HP, not while invisible (a cast ends Shadow Walk,
-- datafeed item 152). Bulldoze's move speed (8-20%, datafeed hero 71) closes the gap. Returns why, extra or nil.
-- [SHy-SB] t= spirit_breaker bulldoze why=chase ... dist= targetSpeed= ownSpeed=
local chaseState = { target = nil, at = nil, dist = nil, grew = false }
function X.ConsiderChaseBulldoze()
	local target = botTarget
	if not Fu.IsValidHero(target) or Fu.IsSuspiciousIllusion(target) then
		chaseState.target = nil
		return nil
	end
	local now = DotaTime()
	local dist = GetUnitToUnitDistance(bot, target)
	if chaseState.target ~= target then
		chaseState.target, chaseState.at, chaseState.dist, chaseState.grew = target, now, dist, false
	elseif now - chaseState.at >= 0.5 then
		chaseState.grew = dist > chaseState.dist
		chaseState.at, chaseState.dist = now, dist
	end
	local mode = bot:GetActiveMode()
	local targetSpeed = target:GetCurrentMovementSpeed() or 0
	local ownSpeed = bot:GetCurrentMovementSpeed() or 0
	local why = BulldozeRules.ChaseWhyNot({
		chasing = mode == BOT_MODE_ATTACK or mode == BOT_MODE_TEAM_ROAM or Fu.IsGoingOnSomeone(bot),
		charging = bot:HasModifier(CHARGE_MODIFIER),
		dist = dist,
		attackRange = bot:GetAttackRange(),
		distGrew = chaseState.grew,
		targetSpeed = targetSpeed,
		ownSpeed = ownSpeed,
		hpRatio = Fu.GetHP(bot),
		invisible = bot:IsInvisible(),
	})
	if why ~= nil then
		return nil
	end
	return "chase", string.format("dist=%d targetSpeed=%d ownSpeed=%d", dist, targetSpeed, ownSpeed)
end
-- #136 after game 106, the maintainer: "bulldoze when runaway, chasing and avoid disables. not upon starting the
-- initiation". After a charge at an enemy hero, Greater Bash stuns 0.9-1.5 s and knocks the target back 143-162
-- (datafeed hero 71: duration, knockback_distance, knockback_duration 0.5), so the distance grows and the chase rule
-- read the start of the fight as a chase: game 106 t=285, 676, 891, 1826, each within 1 s of the charge's end
-- (t=1826: Dark Willow at targetSpeed=100 died a second later). 2 s = the longest stun + the knockback.
X.BULLDOZE_AFTER_CHARGE = 2.0
-- [SHy-SB] t= spirit_breaker bulldoze-skip why=initiation src=engage|after-charge target= dist= since=, at most every
-- 10s: a Bulldoze the old rules would have cast at the start of a fight.
function X.LogBulldozeSkip(src, target, since)
	local now = DotaTime()
	if now - (bulldozeState.skipLog or -99) < 10 then
		return
	end
	bulldozeState.skipLog = now
	print(
		string.format(
			"[SHy-SB] t=%.0f spirit_breaker bulldoze-skip why=initiation src=%s target=%s dist=%d since=%.1f",
			now,
			src,
			shortName(target),
			Fu.IsValidHero(target) and math.floor(GetUnitToUnitDistance(bot, target)) or -1,
			since or -1
		)
	)
end
-- desire, why ("chase" | "retreat"), extra (the chase line's fields). The incoming-disable cast is
-- X.ConsiderBulldozeIncoming (before the charge). No engage cast (#136 after game 106, above).
function X.ConsiderBulldoze()
	if not bulldozeAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	botTarget = Fu.GetProperTarget(bot)
	local chaseWhy, chaseExtra = X.ConsiderChaseBulldoze()
	if chaseWhy ~= nil then
		local since = DotaTime() - (chargeEnd.endedAt or -99)
		if chargeEnd.endedOnHero and since < X.BULLDOZE_AFTER_CHARGE then
			X.LogBulldozeSkip("after-charge", botTarget, since)
		else
			return BOT_ACTION_DESIRE_HIGH, chaseWhy, chaseExtra
		end
	end
	-- The old engage cast (target within 600, a hero hit him in the last second): now only a skip line.
	if
		isEngaging
		and Fu.IsValidHero(botTarget)
		and Fu.IsInRange(bot, botTarget, 600)
		and bot:WasRecentlyDamagedByAnyHero(1)
		and not Fu.IsSuspiciousIllusion(botTarget)
	then
		X.LogBulldozeSkip("engage", botTarget, nil)
	end
	if isRetreating and not bot:IsStunned() then
		-- #136 game 102: chased or not (Dark Willow stood and cast at t=362); hit by 2+ heroes, or under 50% HP
		-- with an enemy hero close or hitting him (BulldozeRules.RetreatWhy). Not when nobody is near.
		local hitBy, enemyClose = 0, false
		for _, enemyHero in pairs(nearbyEnemies or {}) do
			if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				if bot:WasRecentlyDamagedByHero(enemyHero, 1.5) then
					hitBy = hitBy + 1
				end
				if Fu.IsInRange(bot, enemyHero, 900) then
					enemyClose = true
				end
			end
		end
		local why = BulldozeRules.RetreatWhy({
			hitBy = hitBy,
			hpRatio = Fu.GetHP(bot),
			hitRecently = bot:WasRecentlyDamagedByAnyHero(2),
			enemyClose = enemyClose,
		})
		if why ~= nil then
			return BOT_ACTION_DESIRE_HIGH, "retreat"
		end
		if
			Fu.IsValidHero(nearbyEnemies[1])
			and Fu.IsInRange(bot, nearbyEnemies[1], 600)
			and Fu.IsChasingTarget(nearbyEnemies[1], bot)
			and not Fu.IsSuspiciousIllusion(nearbyEnemies[1])
			and not Fu.IsDisabled(nearbyEnemies[1])
		then
			return BOT_ACTION_DESIRE_HIGH, "retreat"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderNetherStrike()
	if not netherStrikeAbility:IsFullyCastable() or bot:HasModifier("modifier_spirit_breaker_charge_of_darkness") then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = netherStrikeAbility:GetCastRange()
	-- datafeed: Nether Strike damage is the "damage" special value (150/250/350); there is no AbilityDamage
	local damage = netherStrikeAbility:GetSpecialValueInt("damage")
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not Fu.IsLocationInChrono(enemyHero:GetLocation())
		then
			if enemyHero:IsChanneling() then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
			if
				Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
		end
	end
	if isEngaging then
		local bestTarget = nil
		local highestDamage = 0
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsInRange(bot, enemyHero, castRange)
				and Fu.CanCastOnMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not Fu.IsLocationInChrono(enemyHero:GetLocation())
				and not enemyHero:HasModifier("modifier_legion_commander_duel")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not X.ChargeUntargetable(enemyHero)
			then
				local alliesNearTarget = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearTarget = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				local estimatedDamage = enemyHero:GetEstimatedDamageToTarget(true, bot, 5, DAMAGE_TYPE_ALL)
				if
					alliesNearTarget ~= nil
					and enemiesNearTarget
					and #alliesNearTarget >= #enemiesNearTarget
					and estimatedDamage > highestDamage
				then
					highestDamage = estimatedDamage
					bestTarget = enemyHero
				end
			end
		end
		if bestTarget ~= nil then
			return BOT_ACTION_DESIRE_HIGH, bestTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderPlanarPocket()
	if
		not planarPocketAbility:IsTrained()
		or not planarPocketAbility:IsFullyCastable()
		or bot:HasModifier("modifier_spirit_breaker_charge_of_darkness")
	then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local radius = planarPocketAbility:GetSpecialValueInt("radius")
	-- datafeed: cast range 700; Barathrum gets the magic resistance whichever hero is targeted
	local castRange = Fu.GetProperCastRange(false, bot, planarPocketAbility:GetCastRange())
	botTarget = Fu.GetProperTarget(bot)
	if Fu.IsInTeamFight(bot, 1200) then
		local enemiesInRadius = Fu.GetEnemiesNearLoc(bot:GetLocation(), radius)
		if enemiesInRadius ~= nil and #enemiesInRadius >= 2 and bot:WasRecentlyDamagedByAnyHero(1) then
			-- pocket the most hurt ally so enemy unit-target spells on it go to Spirit Breaker
			local ally, allyHp = nil, 1
			for _, allyHero in pairs(Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(allyHero)
					and allyHero ~= bot
					and not allyHero:IsIllusion()
					and allyHero:WasRecentlyDamagedByAnyHero(2)
					and Fu.GetHP(allyHero) < allyHp
				then
					ally, allyHp = allyHero, Fu.GetHP(allyHero)
				end
			end
			if ally ~= nil then
				return BOT_ACTION_DESIRE_HIGH, ally
			end
			-- no hurt ally: still cast for the magic resistance, on a nearby enemy hero
			for _, enemyHero in pairs(enemiesInRadius) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.IsInRange(bot, enemyHero, castRange)
					and not Fu.IsSuspiciousIllusion(enemyHero)
				then
					return BOT_ACTION_DESIRE_HIGH, enemyHero
				end
			end
		end
	end
	if isEngaging then
		if
			Fu.IsValidHero(botTarget) -- datafeed: Planar Pocket targets heroes only (target_type 1)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, 600)
			and bot:WasRecentlyDamagedByAnyHero(1)
			and not Fu.IsChasingTarget(bot, botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if isRetreating then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
		if
			nearbyAllies ~= nil
			and nearbyEnemies ~= nil
			and Fu.IsValidHero(nearbyEnemies[1])
			and Fu.IsInRange(bot, nearbyEnemies[1], 600)
			and Fu.IsChasingTarget(nearbyEnemies[1], bot)
			and not Fu.IsSuspiciousIllusion(nearbyEnemies[1])
			and not Fu.IsDisabled(nearbyEnemies[1])
		then
			local chaserAllies = Fu.GetNearbyHeroes(nearbyEnemies[1], 1200, false, BOT_MODE_NONE)
			if chaserAllies ~= nil and (#chaserAllies > #nearbyAllies or bot:WasRecentlyDamagedByAnyHero(1)) then
				return BOT_ACTION_DESIRE_HIGH, nearbyEnemies[1]
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- #47 (live game, build 56070de, 10:28): a Blood Grenade cast from the shared item code during a save charge ended the
-- charge 752 from Dark Willow, and he walked into her and Sniper alone. While the charge lock holds (the charge
-- modifier is on, and not a retreat out of a charge that is not the escape), only the allowlisted casts go out (the
-- charge itself, Bulldoze, Shadow Blade, Silver Edge, Magic Wand); every other cast order on this bot is refused,
-- no-target or not. The list and its evidence (maintainer, match logs, game data): bots/lib/systems/charge_cast_rules.lua.
-- Installed last in the file and chained to any wrapper set on the same order before it, so another wrapper of these
-- orders in this file keeps working (a wrapper installed after this one would have to chain the same way).
-- [SHy-SB] charge-cast-block rule=allow|block: once per cast ability per charge (a new charge order starts the list
-- again), whether it went out or was refused.
do
	local ChargeCastRules = require(GetScriptDirectory() .. "/lib/systems/charge_cast_rules")
	local castRuleLogged = {}
	local function castAbilityName(ability)
		if ability == nil or type(ability) == "number" then
			return nil
		end
		local ok, name = pcall(ability.GetName, ability)
		if ok and type(name) == "string" then
			return name
		end
		return nil
	end
	local function noteChargeCast(rule, method, name)
		if castRuleLogged[name] then
			return
		end
		castRuleLogged[name] = true
		local target = bot._chargeTarget
		local targetName, dist = "-", -1
		if target ~= nil and not target:IsNull() then
			targetName = target:GetUnitName()
			if target:CanBeSeen() then
				dist = GetUnitToUnitDistance(bot, target)
			end
		end
		print(
			string.format(
				"[SHy-SB] t=%.0f spirit_breaker charge-cast-block rule=%s ability=%s method=%s target=%s dist=%d mode=%s",
				DotaTime(),
				rule,
				name,
				method,
				targetName,
				dist,
				tostring(bot:GetActiveMode())
			)
		)
	end
	if CDOTA_Bot_Script ~= nil then
		for _, method in ipairs(ChargeCastRules.CAST_METHODS) do
			if CDOTA_Bot_Script[method] ~= nil then
				local previous = bot[method]
				if previous == CDOTA_Bot_Script[method] then
					previous = nil
				end
				bot[method] = function(self, ability, ...)
					if self == bot then
						local name = castAbilityName(ability)
						if name == ChargeCastRules.CHARGE_ABILITY then
							castRuleLogged = {}
						else
							local ok, locked = pcall(chargeLocked)
							if ok and locked then
								if ChargeCastRules.BlockCast(locked, name) then
									pcall(noteChargeCast, "block", method, name or "?")
									return nil
								end
								pcall(noteChargeCast, "allow", method, name)
							end
						end
					end
					return (previous or CDOTA_Bot_Script[method])(self, ability, ...)
				end
			end
		end
	end
end
return X
