-- Templar Assassin: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local TrapRules = require(GetScriptDirectory() .. "/lib/systems/ta_trap_rules")
local TrapState = require(GetScriptDirectory() .. "/lib/systems/ta_trap_state")
local MeldHide = require(GetScriptDirectory() .. "/lib/systems/ta_meld_rules")
local TaHunt = require(GetScriptDirectory() .. "/lib/systems/ta_hunt_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 10, 0 } }
-- 1 Refraction, 2 Meld, 3 Psi Blades, 6 Psionic Trap. Dotabuff (2026-11-17): Meld at 1/3/5/7, Psi Blades
-- at 2/4/8/9, and one early Refraction point (17-38% of players take it at each of levels 1-7),
-- then Refraction maxed at 12-15. One Refraction at 3, so the bot is not without it until 11.
local tAllAbilityBuildList = { { 2, 3, 1, 3, 2, 6, 2, 3, 3, 2, 6, 1, 1, 1, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sphereOrBkb = RandomInt(1, 9) > 6 and "item_sphere" or "item_black_king_bar"
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 33,048 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_power_treads",
	"item_desolator",
	"item_blink",
	"item_lesser_crit",
	"item_hurricane_pike",
	"item_greater_crit",
	"item_black_king_bar",
	"item_aghanims_shard",
	"item_swift_blink",
	"item_travel_boots",
	"item_moon_shard",
	"item_ultimate_scepter_2",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 15,490 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_desolator",
	"item_blink",
	"item_lesser_crit",
	"item_black_king_bar",
	"item_greater_crit",
	"item_monkey_king_bar",
	"item_aghanims_shard",
	"item_swift_blink",
	"item_travel_boots",
	"item_moon_shard",
	"item_ultimate_scepter_2",
	"item_travel_boots_2",
}
sRoleItemsBuyList["pos_4"] = sRoleItemsBuyList["pos_1"]
sRoleItemsBuyList["pos_5"] = sRoleItemsBuyList["pos_1"]
-- Stratz 7.42a, week of 10 Dec 2026: pos 3 has 558 matches, built from pos 1 (33,048) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = sRoleItemsBuyList["pos_1"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_TA" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
bot._taTraps = bot._taTraps or {}
function X.MinionThink(minion)
	if Minion.IsValidUnit(minion) then
		if minion:GetUnitName() ~= "npc_dota_templar_assassin_psionic_trap" then
			Minion.IllusionThink(minion)
			return
		else
			-- Remember the trap for Psionic Projection (X.ConsiderTrapTeleport): the engine hands every trap here.
			bot._taTraps[minion] = true
			-- Safe proxy: the datafeed does not list templar_assassin_self_trap (a trap-unit ability), so if
			-- it is gone a nil here would error on p:IsFullyCastable() every MinionThink.
			local selfTrapAbility = SafeAbility(
				minion:GetAbilityByName("templar_assassin_self_trap"),
				"templar_assassin_self_trap",
				"templar_assassin"
			)
			X.TrapThink(minion, selfTrapAbility)
		end
	end
end
function X.IsEnemyRegenning(enemies)
	for _, enemy in pairs(enemies) do
		if
			enemy ~= nil
			and enemy:CanBeSeen()
			and enemy:IsAlive()
			and (
				enemy:GetHealth() < 240
				or enemy:HasModifier("modifier_clarity_potion")
				or enemy:HasModifier("modifier_bottle_regeneration")
				or enemy:HasModifier("modifier_rune_regen")
				or enemy:HasModifier("modifier_item_urn_heal")
				or enemy:HasModifier("modifier_item_spirit_vessel_heal")
			)
		then
			return true
		end
	end
	return false
end
local refractionAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "templar_assassin")
local meldAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[2]), "sAbilityList[2]", "templar_assassin")
local psionicTrapAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "templar_assassin")
local refractionDesire
local meldDesire
local psionicTrapDesire, psionicTrapLocation
local roshanLocation = nil
local midTrapLocation = nil
local topTowerLocation = nil
local bottomTowerLocation = nil
local runeList = { RUNE_BOUNTY_1, RUNE_BOUNTY_2, RUNE_BOUNTY_3, RUNE_BOUNTY_4, RUNE_POWERUP_1, RUNE_POWERUP_2 }
local lastTrapScanTime = 0
local runeLocations = {}
local neutralCamps = {}
local mpRatio, hpRatio, botLevel
local botTarget
-- Scepter: Psionic Projection (templar_assassin_trap_teleport, #184). Datafeed 7.42 (hero_id 46): channelled 2 s,
-- point order, teleports her to a Psionic Trap and detonates it as if fully charged with 400 extra damage; cd 10,
-- mana 50. Hidden without the Scepter (Fu.CanCastAbility checks IsHidden).
local trapTeleportAbility = SafeAbility(
	bot:GetAbilityByName("templar_assassin_trap_teleport"),
	"templar_assassin_trap_teleport",
	"templar_assassin"
)
local trapTeleportDesire, trapTeleportLocation, trapTeleportWhy
function X.SkillsComplement()
	-- Meld hide (#390, game 132 request): a hide that outlived its cast hold ends here; the after line 10 s later.
	if X.MeldHideTick() then
		return
	end
	-- Lone pick (#390, game 132 request): a pick that outlived its cast hold goes on (or ends) here.
	if X.LonePickTick() then
		return
	end
	X.TAConsiderTarget()
	X.CheckTrapTeleport()
	if Fu.CanNotUseAbility(bot) or bot:HasModifier("modifier_templar_assassin_meld") then
		return
	end
	local context = AbilityContext.Build(bot)
	botTarget = context.target
	botLevel = context.level
	mpRatio = context.mp
	hpRatio = context.hp
	if X.ConsiderMeldHide() then
		return
	end
	if X.ConsiderLonePick() then
		return
	end
	if midTrapLocation == nil then
		local enemyMidTower = GetTower(GetOpposingTeam(), TOWER_MID_1)
		local allyMidTower = GetTower(GetTeam(), TOWER_MID_1)
		midTrapLocation = Fu.GetUnitTowardDistanceLocation(bot, allyMidTower, 928)
		topTowerLocation = GetTower(GetTeam(), TOWER_TOP_1):GetLocation()
		bottomTowerLocation = GetTower(GetTeam(), TOWER_BOT_1):GetLocation()
	end
	trapTeleportDesire, trapTeleportLocation, trapTeleportWhy = X.ConsiderTrapTeleport()
	if trapTeleportDesire > 0 then
		bot._trapTeleport =
			{ at = DotaTime(), to = trapTeleportLocation, why = trapTeleportWhy, from = bot:GetLocation() }
		pcall(
			print,
			string.format(
				"[SHy-GRANTED] t=%.0f templar_assassin cast=templar_assassin_trap_teleport why=%s dist=%d hp=%.2f",
				DotaTime(),
				trapTeleportWhy,
				math.floor(GetUnitToLocationDistance(bot, trapTeleportLocation)),
				hpRatio or 0
			)
		)
		bot:Action_ClearActions(false)
		bot:ActionQueue_UseAbilityOnLocation(trapTeleportAbility, trapTeleportLocation)
		return
	end
	psionicTrapDesire, psionicTrapLocation = X.ConsiderR()
	if psionicTrapDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnLocation(psionicTrapAbility, psionicTrapLocation)
		return
	end
	-- #390: Psionic Projection to a trap by the lane she defends (X.ConsiderDefendProjection).
	if X.DefendProjectionThink() then
		return
	end
	refractionDesire = X.ConsiderQ()
	if refractionDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbility(refractionAbility)
		return
	end
	meldDesire = X.ConsiderW()
	if meldDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbility(meldAbility)
		return
	end
end
-- Her live traps (MinionThink records each one), dead ones dropped.
function X.LiveTraps()
	local traps = {}
	for trap in pairs(bot._taTraps) do
		if trap:IsNull() or not trap:IsAlive() then
			bot._taTraps[trap] = nil
		else
			traps[#traps + 1] = trap
		end
	end
	return traps
end
-- Escape: retreating with no enemy hero within 900 (the 2 s channel would be stopped), to the trap that saves at
-- least 2000 of the walk home and has no enemy seen near it. Engage: fighting a hero 1200+ away that stands within
-- 350 of a trap, not outnumbered there; she lands on the trap and it detonates under the target.
function X.ConsiderTrapTeleport()
	if
		not Fu.CanCastAbility(trapTeleportAbility)
		or bot:IsRooted()
		or bot._trapTeleport ~= nil
		or DotaTime() < (bot._trapTeleportRetryAt or -999)
	then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local traps = X.LiveTraps()
	if #traps == 0 or #Fu.GetNearbyHeroes(bot, 900, true, BOT_MODE_NONE) > 0 then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if Fu.IsRetreating(bot) then
		local fountain = Fu.GetTeamFountain()
		local bestTrap, bestDistance = nil, Fu.GetDistanceFromAllyFountain(bot) - 2000
		for _, trap in pairs(traps) do
			local trapDistance = Fu.GetDistance(trap:GetLocation(), fountain)
			if trapDistance < bestDistance and #Fu.GetLastSeenEnemiesNearLoc(trap:GetLocation(), 1200) == 0 then
				bestTrap, bestDistance = trap, trapDistance
			end
		end
		if bestTrap ~= nil then
			return BOT_ACTION_DESIRE_HIGH, bestTrap:GetLocation(), "escape"
		end
	end
	if
		Fu.IsGoingOnSomeone(bot)
		and Fu.IsValidHero(botTarget)
		and not Fu.IsSuspiciousIllusion(botTarget)
		and GetUnitToUnitDistance(bot, botTarget) > 1200
		and (hpRatio or 0) > 0.5
	then
		for _, trap in pairs(traps) do
			if GetUnitToUnitDistance(trap, botTarget) <= 350 then
				local targetLocation = botTarget:GetLocation()
				local alliesThere = #Fu.GetAlliesNearLoc(targetLocation, 1200)
				local enemiesThere = #Fu.GetEnemiesNearLoc(targetLocation, 1200)
				if enemiesThere <= alliesThere + 1 then
					return BOT_ACTION_DESIRE_HIGH, trap:GetLocation(), "engage"
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end
-- [SHy-GRANTED] trap-teleport result, 3 s after the order: channelled= (she was seen channelling) and arrived=
-- (channelled and now within 500 of the trap; walking there does not count). Not arrived (channel broken, trap gone,
-- or the order refused, which starts no cooldown): no new try for 15 s, so a refused order is not repeated.
function X.CheckTrapTeleport()
	local pending = bot._trapTeleport
	if pending == nil then
		return
	end
	if bot:IsChanneling() then
		pending.channelled = true
		return
	end
	if DotaTime() - pending.at < 3 then
		return
	end
	bot._trapTeleport = nil
	local distance = GetUnitToLocationDistance(bot, pending.to)
	local arrived = pending.channelled == true and distance <= 500
	if not arrived then
		bot._trapTeleportRetryAt = DotaTime() + 15
	end
	pcall(
		print,
		string.format(
			"[SHy-GRANTED] t=%.0f templar_assassin trap-teleport-result why=%s channelled=%s arrived=%s dist=%d moved=%d",
			DotaTime(),
			pending.why,
			tostring(pending.channelled == true),
			tostring(arrived),
			math.floor(distance),
			math.floor(GetUnitToLocationDistance(bot, pending.from))
		)
	)
end
function X.ConsiderQ()
	if not refractionAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	local attackRange = bot:GetAttackRange()
	local attackDamage = bot:GetAttackDamage()
	local bonusDamage = refractionAbility:GetSpecialValueInt("bonus_damage")
	local totalDamage = attackDamage + bonusDamage
	local damageType = DAMAGE_TYPE_PHYSICAL
	local abilityLevel = refractionAbility:GetLevel()
	local manaCost = refractionAbility:GetManaCost()
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	if hpRatio < 0.8 then
		for _, enemyHero in pairs(enemyHeroes) do
			if bot:WasRecentlyDamagedByHero(enemyHero, 1.0) and enemyHero:GetAttackTarget() == bot then
				return BOT_ACTION_DESIRE_MODERATE
			end
		end
	end
	if
		hpRatio < 0.11
		and not bot:IsInvisible()
		and (
			bot:WasRecentlyDamagedByAnyHero(4.0)
			or bot:WasRecentlyDamagedByCreep(2.0)
			or bot:WasRecentlyDamagedByTower(2.0)
		)
	then
		return BOT_ACTION_DESIRE_MODERATE
	end
	if bot:GetActiveMode() == BOT_MODE_LANING or botLevel <= 7 then
		local laneCreeps = bot:GetNearbyLaneCreeps(800, true)
		if mpRatio > 0.28 and #laneCreeps >= 4 then
			for _, creep in pairs(laneCreeps) do
				if
					Fu.IsValid(creep)
					and not creep:HasModifier("modifier_fountain_glyph")
					and Fu.IsInRange(bot, creep, attackRange + 300)
					and Fu.CanKillTarget(creep, totalDamage, damageType)
				then
					return BOT_ACTION_DESIRE_MODERATE
				end
			end
		end
	end
	if Fu.IsRetreating(bot) then
		for _, enemyHero in pairs(enemyHeroes) do
			if bot:WasRecentlyDamagedByHero(enemyHero, 2.0) or hpRatio < 0.25 then
				return BOT_ACTION_DESIRE_MODERATE
			end
		end
	end
	if Fu.IsNotAttackProjectileIncoming(bot, 1600) or Fu.GetAttackProjectileDamageByRange(bot, 1600) >= 110 then
		return BOT_ACTION_DESIRE_MODERATE
	end
	if
		(Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot))
		and Fu.IsAllowedToSpam(bot, manaCost)
		and abilityLevel >= 3
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(1600, true)
		if #laneCreeps >= 2 then
			local healthiestCreep = Fu.GetMostHpUnit(laneCreeps)
			if
				Fu.IsValid(healthiestCreep)
				and (healthiestCreep:GetHealth() >= 400 or #laneCreeps >= 5)
				and not healthiestCreep:HasModifier("modifier_fountain_glyph")
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if
		Fu.IsFarming(bot)
		and abilityLevel >= 2
		and (bot:GetAttackDamage() < 200 or mpRatio > 0.49)
		and mpRatio > 0.3
	then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(800)
		if #neutralCreeps >= 2 then
			local healthiestCreep = Fu.GetMostHpUnit(neutralCreeps)
			if
				Fu.IsValid(healthiestCreep)
				and (healthiestCreep:GetHealth() >= 400 or #neutralCreeps >= 3)
				and Fu.IsInRange(healthiestCreep, bot, attackRange + 50)
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) and abilityLevel >= 2 then
		if Fu.IsValidHero(botTarget) and Fu.CanBeAttacked(botTarget) and Fu.IsInRange(botTarget, bot, 2000) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if bot:GetActiveMode() == BOT_MODE_ROSHAN then
		local attackTarget = bot:GetAttackTarget()
		if
			Fu.IsRoshan(attackTarget)
			and Fu.GetHP(attackTarget) > 0.3
			and Fu.IsInRange(attackTarget, bot, attackRange)
		then
			return BOT_ACTION_DESIRE_LOW
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(botTarget, bot, 800) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if
		bot:HasModifier("modifier_rune_regen")
		or abilityLevel >= 3 and mpRatio > 0.96 and bot:HasModifier("modifier_fountain_aura_buff")
	then
		return BOT_ACTION_DESIRE_LOW
	end
	if botLevel >= 12 and bot:GetMana() > 325 then
		local enemyHeroes = Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE)
		local laneCreeps = bot:GetNearbyLaneCreeps(1600, true)
		local enemyTowers = bot:GetNearbyTowers(1600, true)
		if #enemyHeroes > 0 or #enemyTowers > 0 or #laneCreeps > 1 or Fu.IsInEnemyArea(bot) and mpRatio > 0.95 then
			return BOT_ACTION_DESIRE_LOW
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Meld hide (#390, maintainer, live game 132: "do TA use meld invisibility as an escape mechanism? she can stay
-- invisible and dont move but if the enemy has dust/sentry or vision then TA can leave meld to run away when damaged").
-- Retreating with a chaser near (MeldHide.ShouldStart), she melds and stands still: bot._castHoldUntil pauses the item
-- think and our wrapped mode Thinks (the item think runs X.CastHoldTick instead), and the outpost mode takes her and
-- gives no order (mode_outpost_generic.lua reads bot._taMeldHideUntil), since the retreat Think is Valve's and the
-- cast hold can't pause it. MeldHide.ShouldBreak ends it, and she walks home.
-- Unverified (logged on every start and end line): whether bot:HasModifier("modifier_truesight") reads true under an
-- enemy Sentry Ward or Gem, whether bot:IsInvisible() turns false then, and whether FindItemSlot sees an enemy's Gem.
-- The ask waits this long for the outpost mode's hold (MELD_HOLD_MODE, BOT_MODE_OUTPOST) before the hide is dropped.
local MELD_ASK_WAIT = 1.0
local MELD_HOLD_MODE = BOT_MODE_OUTPOST or 26
local MELD_SEEN_BACKOFF = 20
local MELD_SEEN_WHY = { damaged = true, truesight = true, dust = true, gem = true, visible = true, near = true }
function X.MeldRevealed()
	if bot:HasModifier("modifier_truesight") then
		return "truesight"
	elseif bot:HasModifier("modifier_item_dustofappearance") then
		return "dust"
	end
	return nil
end
function X.MeldGemNear(enemies)
	for _, enemy in pairs(enemies) do
		if Fu.IsValidHero(enemy) and GetUnitToUnitDistance(bot, enemy) <= MeldHide.CHASE_RANGE then
			local ok, slot = pcall(enemy.FindItemSlot, enemy, "item_gem")
			if ok and slot ~= nil and slot >= 0 and slot <= 5 then
				return true
			end
		end
	end
	return false
end
function X.MeldNearest(enemies)
	local nearest = math.huge
	for _, enemy in pairs(enemies) do
		if Fu.IsValidHero(enemy) then
			nearest = math.min(nearest, GetUnitToUnitDistance(bot, enemy))
		end
	end
	return nearest
end
function X.ConsiderMeldHide()
	if bot._taMeldHide ~= nil or not Fu.IsRetreating(bot) or DotaTime() < (bot._taMeldHideBackoffUntil or -1) then
		return false
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, MeldHide.CLEAR_RANGE, true, BOT_MODE_NONE)
	local enemies = {}
	for _, enemy in pairs(enemyHeroes) do
		if Fu.IsValidHero(enemy) then
			enemies[#enemies + 1] = {
				dist = GetUnitToUnitDistance(bot, enemy),
				chasing = Fu.IsChasingTarget(enemy, bot) or enemy:GetAttackTarget() == bot,
			}
		end
	end
	if #enemies == 0 then
		return false
	end
	local revealed = X.MeldRevealed()
	local start, why, nearest = MeldHide.ShouldStart({
		retreating = true,
		meldReady = meldAbility:IsFullyCastable(),
		invisible = bot:IsInvisible(),
		revealed = revealed,
		gemNear = X.MeldGemNear(enemyHeroes),
		towerNear = #bot:GetNearbyTowers(MeldHide.TOWER_RANGE, true) > 0,
		enemies = enemies,
	})
	if not start then
		-- Why a hide was refused with an enemy hero in chase range (10 s per reason).
		if why ~= "no-chaser" and why ~= "no-meld" and nearest <= MeldHide.CHASE_RANGE then
			X.TrapLog("meldskip" .. why, 10, "meld-hide skip why=%s nearest=%.0f hp=%.2f", why, nearest, Fu.GetHP(bot))
		end
		return false
	end
	-- Ask first (the Spirit Breaker pattern): the outpost mode takes her at its next desire read (about 3 a second);
	-- Meld goes out once it has her, or a move from the retreat Think would break it at once.
	local now = DotaTime()
	bot._taMeldHide = {
		askAt = now,
		hp0 = bot:GetHealth(),
		lastHp = bot:GetHealth(),
		enemies = #enemies,
		deaths = GetHeroDeaths(bot:GetPlayerID()) or 0,
	}
	bot._taMeldHideUntil = now + MELD_ASK_WAIT + MeldHide.MAX_TIME + 0.5
	return true
end
-- The ask: cast Meld once the outpost mode has her (no order from its Think), then hold. False when the ask is
-- dropped (another mode kept her for MELD_ASK_WAIT, Meld is not castable or an enemy is on her).
function X.MeldHideAskStep(hide, now)
	-- The outpost mode is active for the hold only while it set its hold flag (its Chain Frost spread or ward return
	-- would move her).
	if
		bot:GetActiveMode() == MELD_HOLD_MODE
		and now < (bot._outpostHoldUntil or -1)
		and meldAbility:IsFullyCastable()
	then
		bot:Action_UseAbility(meldAbility)
		hide.at = now
		bot._taMeldHideUntil = now + MeldHide.MAX_TIME + 0.5
		bot._castHoldUntil = bot._taMeldHideUntil
		X.TrapLog(
			nil,
			0,
			"meld-hide start hp=%.2f enemies=%d nearest=%.0f waited=%.2f inv=%s",
			Fu.GetHP(bot),
			hide.enemies,
			X.MeldNearest(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)),
			now - hide.askAt,
			bot:IsInvisible() and "yes" or "no"
		)
		return true
	end
	local nearest = X.MeldNearest(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE))
	if now - hide.askAt < MELD_ASK_WAIT and meldAbility:IsFullyCastable() and nearest > MeldHide.MIN_GAP then
		return true
	end
	X.TrapLog(
		nil,
		0,
		"meld-hide skip why=no-hold mode=%d waited=%.2f nearest=%.0f",
		bot:GetActiveMode(),
		now - hide.askAt,
		nearest == math.huge and -1 or nearest
	)
	bot._taMeldHide = nil
	bot._taMeldHideUntil = nil
	return false
end
-- Runs every think while she hides (from X.CastHoldTick, or SkillsComplement once the hold lapsed). Returns true while
-- the hide holds (no other order this frame) or when it just ended with a move home.
function X.MeldHideTick()
	local now = DotaTime()
	local after = bot._taMeldHideAfter
	if after ~= nil and now - after.at >= 10 then
		-- The effect: alive 10 s after the end (no new death), and how far the chasers are.
		bot._taMeldHideAfter = nil
		local died = (GetHeroDeaths(bot:GetPlayerID()) or 0) > after.deaths
		X.TrapLog(
			nil,
			0,
			"meld-hide after why=%s died=%s hp=%.2f enemyNearest=%.0f",
			after.why,
			died and "yes" or "no",
			Fu.GetHP(bot),
			bot:IsAlive() and X.MeldNearest(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)) or -1
		)
	end
	local hide = bot._taMeldHide
	if hide == nil then
		return false
	end
	if hide.at == nil then
		return X.MeldHideAskStep(hide, now)
	end
	local enemyHeroes = bot:IsAlive() and Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
	local nearest = X.MeldNearest(enemyHeroes)
	local hp = bot:GetHealth()
	local brk, why = MeldHide.ShouldBreak({
		secs = now - hide.at,
		melded = bot:HasModifier("modifier_templar_assassin_meld"),
		invisible = bot:IsInvisible(),
		hp = hp,
		lastHp = hide.lastHp,
		heroHit = bot:WasRecentlyDamagedByAnyHero(0.3),
		revealed = X.MeldRevealed(),
		gemNear = X.MeldGemNear(enemyHeroes),
		nearest = nearest,
	})
	if not bot:IsAlive() or (GetHeroDeaths(bot:GetPlayerID()) or 0) > hide.deaths then
		brk, why = true, "died"
	end
	hide.lastHp = hp
	if not brk then
		return true
	end
	bot._taMeldHide = nil
	bot._taMeldHideUntil = nil
	bot._castHoldUntil = nil
	-- The after line compares deaths with the start's count when she died in the hide (it then says died=yes).
	local deathsNow = why == "died" and hide.deaths or (GetHeroDeaths(bot:GetPlayerID()) or 0)
	-- Seen or hit through the hide: no new hide for MELD_SEEN_BACKOFF (a reveal the API does not show, such as a Sentry
	-- Ward if modifier_truesight does not read, would otherwise loop hide, hit, hide as Meld comes back).
	if MELD_SEEN_WHY[why] then
		bot._taMeldHideBackoffUntil = now + MELD_SEEN_BACKOFF
	end
	bot._taMeldHideAfter = { at = now, why = why, deaths = deathsNow }
	X.TrapLog(
		nil,
		0,
		"meld-hide end why=%s secs=%.1f hp0=%.2f hp1=%.2f enemyNearest=%.0f inv=%s",
		why,
		now - hide.at,
		hide.hp0 / bot:GetMaxHealth(),
		hp / bot:GetMaxHealth(),
		nearest == math.huge and -1 or nearest,
		bot:IsInvisible() and "yes" or "no"
	)
	if why == "died" then
		return false
	end
	-- Run: home now; the outpost mode's hold (bot._outpostHoldUntil, at most 0.5 s more) gives no order meanwhile,
	-- then the retreat mode takes over.
	bot:Action_MoveToLocation(Fu.GetTeamFountain())
	return true
end
function X.CastHoldTick()
	pcall(X.MeldHideTick)
	pcall(X.LonePickTick)
end
-- Lone pick (#390, maintainer, live game 132: "do TA hunt lone enemy? she may put trap behind the target, blink to near
-- enemy so that they are inside TA attack range then meld and hit them. spring trap when they try to escape").
-- TaHunt.PickTarget finds an enemy hero alone (no other within 1200, no enemy tower within 900) that her Meld hit plus
-- 3 s of hits kills, in reach (attack range + 300, or with a ready Blink). Steps, all under the cast hold
-- (bot._castHoldUntil: our mode Thinks and the item think pause, X.CastHoldTick runs) and the outpost mode's hold
-- (bot._taPickHoldUntil, mode_outpost_generic.lua: no order from Valve's modes either):
--   charge  a Psionic Trap TRAP_BEHIND behind the target on its escape path (TrapRules.EscapeSpot toward its tower or
--           Ancient), charging up to TaHunt.CHARGE_WAIT; abort when a second enemy comes, the target is lost or she
--           drops to PICK_RETREAT_HP
--   blink   to TaHunt.LandingSpot (the far side from its escape, so it runs into the trap), unless already in range
--   meld    Meld (cast point 0) and the attack order at once; the hit ends Meld for the bonus damage and armor cut
--   hit     keep attacking; the trap springs when the target is inside and walks away or leaves her range (TrapThink,
--           TaHunt.ShouldSpring); kill, escaped or abort ends it.
-- [SHy-TA] lone-pick start target= dist= trap=yes|no blink=yes|no and lone-pick end why= secs= targetHp0= targetHp1=
-- trapSprung= trapHit=.
local PICK_SCAN_EVERY = 0.5
local PICK_COOLDOWN = 15
local PICK_RETREAT_HP = 0.3
local PICK_MODE_WAIT = 1.0
-- A retreat desire this high (the hard retreat's 0.98, blink_rules.lua ESCAPE_DESIRE) ends the pick.
local PICK_RETREAT_DESIRE = 0.9
-- After the Blink order, no other order until it went out (the item on cooldown or she is near), at most this long.
local PICK_BLINK_WAIT = 0.6
function X.PickTargetOk(target)
	return Fu.IsValidHero(target)
		and target:CanBeSeen()
		and not target:IsInvulnerable()
		and not target:IsAttackImmune()
		and not Fu.IsSuspiciousIllusion(target)
end
function X.PickOthers(target)
	local others = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(target:GetLocation(), TaHunt.ALONE_RADIUS)) do
		if enemy ~= target then
			others = others + 1
		end
	end
	return others
end
function X.PickTowerNear(target, homes)
	local location = target:GetLocation()
	for _, home in ipairs(homes) do
		local dx, dy = home.x - location.x, home.y - location.y
		if dx * dx + dy * dy <= TaHunt.TOWER_RADIUS * TaHunt.TOWER_RADIUS then
			return true
		end
	end
	return false
end
function X.ConsiderLonePick()
	local now = DotaTime()
	if bot._taPick ~= nil or bot._taMeldHide ~= nil or now < (bot._taPickNextAt or -1) or Fu.IsRetreating(bot) then
		return false
	end
	bot._taPickNextAt = now + PICK_SCAN_EVERY
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	if #enemyHeroes == 0 then
		return false
	end
	local homes = X.EnemyHomes()
	local blinkReady = Fu.CanBlinkDagger(bot)
	local raw = TaHunt.Burst(
		bot:GetAttackDamage(),
		meldAbility:GetSpecialValueInt("bonus_damage"),
		bot:GetSecondsPerAttack(),
		TaHunt.BURST_WINDOW
	)
	local enemies, handles = {}, {}
	for _, enemy in pairs(enemyHeroes) do
		if Fu.IsValidHero(enemy) then
			local ok = X.PickTargetOk(enemy)
			enemies[#enemies + 1] = {
				ok = ok,
				dist = GetUnitToUnitDistance(bot, enemy),
				hp = enemy:GetHealth(),
				burst = ok and enemy:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL) or 0,
				others = ok and X.PickOthers(enemy) or 0,
				towerNear = ok and X.PickTowerNear(enemy, homes),
			}
			handles[#enemies] = enemy
		end
	end
	local index, why = TaHunt.PickTarget({
		hp = Fu.GetHP(bot),
		attackRange = bot:GetAttackRange(),
		blinkReady = blinkReady,
		meldReady = meldAbility:IsFullyCastable() and bot:GetMana() >= meldAbility:GetManaCost(),
		enemies = enemies,
	})
	if index == nil then
		-- A lone enemy in reach that she would not kill or that stands by its tower (20 s per reason).
		if why == "tough" or why == "tower" then
			X.TrapLog("pickskip" .. why, 20, "lone-pick skip why=%s hp=%.2f", why, Fu.GetHP(bot))
		end
		return false
	end
	local target = handles[index]
	local location = target:GetLocation()
	local targetPos = { x = location.x, y = location.y }
	local myLocation = bot:GetLocation()
	local myPos = { x = myLocation.x, y = myLocation.y }
	local home = TrapRules.EscapeHome(targetPos, homes, myPos)
	bot._taPick = {
		target = target,
		phase = "charge",
		at = now,
		phaseAt = now,
		home = home,
		targetHp0 = Fu.GetHP(target),
		deaths = GetHeroDeaths(bot:GetPlayerID()) or 0,
	}
	local pick = bot._taPick
	-- The trap behind it: TRAP_BEHIND on its escape path (a lead that gives that distance at its speed).
	if psionicTrapAbility:IsFullyCastable() then
		local speed = math.max(target:GetCurrentMovementSpeed(), 100)
		local castPoint = psionicTrapAbility:GetCastPoint()
		local spot, ahead = TrapRules.EscapeSpot(
			targetPos,
			nil,
			home,
			speed,
			TaHunt.TRAP_BEHIND / speed - castPoint,
			psionicTrapAbility:GetCastRange(),
			myPos,
			X.IsSpotPassable,
			castPoint
		)
		if spot ~= nil then
			local at = Vector(spot.x, spot.y, location.z)
			if X.FightTrap("pick", at, { kind = "escape", ahead = ahead, why = "pick" }) then
				bot:Action_UseAbilityOnLocation(psionicTrapAbility, at)
				pick.trap = { x = spot.x, y = spot.y }
				pick.trapAt = now
			end
		end
	end
	bot._taPickHoldUntil = now + TaHunt.CHARGE_WAIT + PICK_MODE_WAIT + TaHunt.HIT_TIME + 1
	bot._castHoldUntil = bot._taPickHoldUntil
	X.TrapLog(
		nil,
		0,
		"lone-pick start target=%s dist=%.0f hp=%.2f trap=%s blink=%s",
		string.gsub(target:GetUnitName(), "npc_dota_hero_", ""),
		GetUnitToUnitDistance(bot, target),
		pick.targetHp0,
		pick.trap ~= nil and "yes" or "no",
		blinkReady and "yes" or "no"
	)
	return true
end
function X.EndLonePick(why)
	local pick = bot._taPick
	local now = DotaTime()
	bot._taPick = nil
	bot._taPickHoldUntil = nil
	bot._castHoldUntil = nil
	bot._taPickNextAt = now + PICK_COOLDOWN
	local target = pick.target
	local targetHp = 0
	if target ~= nil and not target:IsNull() and target:IsAlive() and target:CanBeSeen() then
		targetHp = Fu.GetHP(target)
	end
	X.TrapLog(
		nil,
		0,
		"lone-pick end why=%s secs=%.1f phase=%s targetHp0=%.2f targetHp1=%.2f trapSprung=%s trapHit=%s blinked=%s melded=%s",
		why,
		now - pick.at,
		pick.phase,
		pick.targetHp0,
		targetHp,
		pick.trapSprung and "yes" or "no",
		pick.trapHit == nil and "-" or (pick.trapHit and "yes" or "no"),
		pick.blinked and "yes" or "no",
		pick.meldAt ~= nil and "yes" or "no"
	)
end
-- One think of a running pick (from X.CastHoldTick, or SkillsComplement once the hold lapsed). True while it runs.
function X.LonePickTick()
	local pick = bot._taPick
	if pick == nil then
		return false
	end
	local now = DotaTime()
	if not bot:IsAlive() or (GetHeroDeaths(bot:GetPlayerID()) or 0) > pick.deaths then
		X.EndLonePick("died")
		return false
	end
	local target = pick.target
	local targetDead = target ~= nil and not target:IsNull() and not target:IsAlive()
	local targetOk = not targetDead and X.PickTargetOk(target)
	local why = TaHunt.StepWhy({
		phase = pick.phase == "charge" and "charge" or "hit",
		secs = now - pick.phaseAt,
		targetOk = targetOk,
		targetDead = targetDead,
		others = targetOk and pick.phase == "charge" and X.PickOthers(target) or 0,
		hp = Fu.GetHP(bot),
		retreatHp = PICK_RETREAT_HP,
		dist = targetOk and GetUnitToUnitDistance(bot, target) or math.huge,
		attackRange = bot:GetAttackRange(),
		-- The outpost hold outranks retreat, so a hard retreat desire (mode_retreat_generic.lua publishes it) ends it.
		retreatHigh = now - (bot._retreatDesireAt or -99) < 1 and (bot._retreatDesireNow or 0) >= PICK_RETREAT_DESIRE,
	})
	if why ~= nil then
		X.EndLonePick(why)
		return true
	end
	local attackRange = bot:GetAttackRange()
	if pick.phase == "charge" then
		local waited = now - pick.phaseAt
		local charged = pick.trapAt == nil or now - pick.trapAt >= TaHunt.CHARGE_WAIT
		local held = bot:GetActiveMode() == MELD_HOLD_MODE and now < (bot._outpostHoldUntil or -1)
		if not charged or not (held or waited >= PICK_MODE_WAIT) then
			return true
		end
		-- Refraction first (the item think and SkillsComplement are paused for the whole pick).
		if not pick.refracted and refractionAbility:IsFullyCastable() then
			pick.refracted = true
			bot:Action_UseAbility(refractionAbility)
			return true
		end
		if GetUnitToUnitDistance(bot, target) > attackRange + TaHunt.WALK_IN then
			local location = target:GetLocation()
			local myLocation = bot:GetLocation()
			local homeDir = nil
			if pick.home ~= nil then
				homeDir = { x = pick.home.x - location.x, y = pick.home.y - location.y }
			end
			local landing = nil
			if Fu.CanBlinkDagger(bot) then
				landing = TaHunt.LandingSpot(
					{ x = location.x, y = location.y },
					homeDir,
					{ x = myLocation.x, y = myLocation.y },
					attackRange
				)
			end
			if landing == nil then
				X.EndLonePick("abort-far")
				return true
			end
			bot:Action_UseAbilityOnLocation(bot.Blink, Vector(landing.x, landing.y, location.z))
			pick.blink = bot.Blink
			pick.phase, pick.phaseAt = "blink", now
			return true
		end
		pick.phase, pick.phaseAt = "meld", now
		return true
	end
	if pick.phase == "blink" then
		-- No order until the Blink went out, or the next order replaces it.
		local okBlink, castable = pcall(function()
			return pick.blink:IsFullyCastable()
		end)
		local gone = not okBlink or not castable
		if
			not gone
			and GetUnitToUnitDistance(bot, target) > attackRange + 50
			and now - pick.phaseAt < PICK_BLINK_WAIT
		then
			return true
		end
		pick.blinked = gone
		pick.phase, pick.phaseAt = "meld", now
	end
	if pick.phase == "meld" then
		-- Out of range (no Blink needed, or it landed short): walk in first; Meld breaks on a move.
		if GetUnitToUnitDistance(bot, target) > attackRange + 50 and now - pick.phaseAt < 2 then
			if bot:GetAttackTarget() ~= target then
				bot:Action_AttackUnit(target, true)
			end
			return true
		end
		if meldAbility:IsFullyCastable() then
			bot:Action_UseAbility(meldAbility)
			bot:ActionQueue_AttackUnit(target, true)
			pick.meldAt = now
		else
			bot:Action_AttackUnit(target, true)
		end
		pick.phase, pick.phaseAt = "hit", now
		return true
	end
	-- hit: keep the attack order on the target (not re-issued while she swings at it).
	if now - pick.phaseAt > 0.5 and bot:GetAttackTarget() ~= target then
		bot:Action_AttackUnit(target, true)
	end
	return true
end
function X.ConsiderW()
	local enemyTowers = bot:GetNearbyTowers(888, true)
	if not meldAbility:IsFullyCastable() or #enemyTowers > 0 or bot:HasModifier("modifier_item_dustofappearance") then
		return BOT_ACTION_DESIRE_NONE
	end
	local incomingDamage = Fu.GetAttackProjectileDamageByRange(bot, 1600)
	if
		incomingDamage > bot:GetAttackDamage() * (botLevel % 10 + 1)
		or incomingDamage > bot:GetHealth() * 0.38
		or bot:IsDisarmed() and bot:GetActiveMode() ~= BOT_MODE_RETREAT
		or bot:IsRooted()
	then
		if not bot:IsInvisible() then
			return BOT_ACTION_DESIRE_MODERATE
		end
	end
	if Fu.IsRunning(bot) then
		return BOT_ACTION_DESIRE_NONE
	end
	local abilityLevel = meldAbility:GetLevel()
	local manaCost = meldAbility:GetManaCost()
	local attackRange = bot:GetAttackRange()
	local attackDamage = bot:GetAttackDamage()
	local bonusDamage = meldAbility:GetSpecialValueInt("bonus_damage")
	local damageType = DAMAGE_TYPE_PHYSICAL
	local totalDamage = attackDamage + bonusDamage
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	if bot:GetActiveMode() == BOT_MODE_ROSHAN then
		local attackTarget = bot:GetAttackTarget()
		if Fu.IsRoshan(attackTarget) and Fu.IsInRange(attackTarget, bot, attackRange + 40) then
			return BOT_ACTION_DESIRE_LOW
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(botTarget, bot, attackRange) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		local attackTarget = bot:GetAttackTarget()
		if
			Fu.IsValidHero(attackTarget)
			and Fu.CanBeAttacked(attackTarget)
			and Fu.IsInRange(attackTarget, bot, attackRange + 64)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
		attackTarget = bot:GetTarget()
		if
			Fu.IsValidHero(attackTarget)
			and Fu.CanBeAttacked(attackTarget)
			and Fu.IsInRange(attackTarget, bot, attackRange + 24)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsFarming(bot) and #enemyHeroes == 0 and mpRatio > 0.28 + (4 - abilityLevel) / 20 then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(800)
		local attackTarget = bot:GetAttackTarget()
		if
			Fu.IsValid(attackTarget)
			and Fu.IsInRange(attackTarget, bot, attackRange + 50)
			and attackTarget:GetHealth() >= attackDamage * 1.18 + bonusDamage
			and (#neutralCreeps > 1 or attackTarget:GetHealth() > attackDamage * 2.28)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if
		(Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot))
		and Fu.IsAllowedToSpam(bot, manaCost)
		and abilityLevel >= 3
		and #enemyHeroes == 0
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(1200, true)
		local allyCreeps = bot:GetNearbyLaneCreeps(800, false)
		if #laneCreeps >= 3 then
			local attackTarget = bot:GetAttackTarget()
			if
				Fu.IsValid(attackTarget)
				and Fu.IsInRange(attackTarget, bot, attackRange + 50)
				and not attackTarget:HasModifier("modifier_fountain_glyph")
				and not Fu.CanKillTarget(attackTarget, attackDamage * 1.2, damageType)
				and (Fu.CanKillTarget(attackTarget, totalDamage * 1.2, damageType) or #allyCreeps <= 1)
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	local attackTarget = bot:GetAttackTarget()
	if
		Fu.IsValid(attackTarget)
		and Fu.IsKeyWordUnit("ranged", attackTarget)
		and not attackTarget:HasModifier("modifier_fountain_glyph")
		and Fu.GetHP(attackTarget) > 0.48
		and Fu.IsInRange(attackTarget, bot, attackRange + 40)
		and not Fu.CanKillTarget(attackTarget, attackDamage * 1.2, damageType)
		and Fu.CanKillTarget(attackTarget, totalDamage * 1.2, damageType)
	then
		return BOT_ACTION_DESIRE_HIGH
	end
	if botLevel > 11 and bot:GetMana() > 280 then
		local attackTarget = bot:GetAttackTarget()
		if
			Fu.IsValid(attackTarget)
			and Fu.IsInRange(attackTarget, bot, attackRange + 50)
			and not Fu.CanKillTarget(attackTarget, attackDamage * 3.28, damageType)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Psionic Trap bookkeeping (#390). Every live trap runs X.TrapThink through MinionThink, which bot_generic.lua throttles
-- to one call per 0.3 s per minion (and skips the very first call). A trap is keyed by its spot (traps do not move);
-- its age is the time since it was first seen plus that skipped 0.3 s, about its placement time; a trap not seen for
-- TRAP_GONE seconds was sprung or killed. trapState.pending is the last lane or vision trap ordered, so the trap that
-- appears there gets its kind ("mine", "vision"; anything else is a "fight" trap) and lane. The state lives in
-- ta_trap_state.lua: this file runs as two copies (bot_generic.lua's MinionThink, ability_item_usage_generic.lua's
-- ConsiderR) that must see the same traps.
local trapState = TrapState.Get(bot:GetPlayerID())
local lanePaths = {}
local TRAP_GONE = 1.5
local TRAP_FIRST_SKIP = 0.3
-- The trap think runs every 0.3 s, so "about to leave the radius" looks 0.5 s ahead.
local TRAP_LOOK_AHEAD = 0.5
local laneNames = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
local laneTowers = {
	[LANE_TOP] = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
	[LANE_MID] = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
	[LANE_BOT] = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
}
-- [SHy-TA] lines: key throttles one line to once per `every` seconds (nil: no throttle).
function X.TrapLog(key, every, fmt, ...)
	local now = DotaTime()
	if key ~= nil then
		if now - (trapState.logTimes[key] or -999) < every then
			return
		end
		trapState.logTimes[key] = now
	end
	print(string.format("[SHy-TA] t=%.0f templar_assassin " .. fmt, now, ...))
end
-- max_traps 5/8/11 and trap_max_charge_duration 3.5 (datafeed hero_id=46), read from the ability when it gives them.
function X.MaxTraps()
	return TrapRules.MaxTraps(psionicTrapAbility:GetLevel(), psionicTrapAbility:GetSpecialValueInt("max_traps"))
end
function X.TrapChargeTime()
	local chargeTime = psionicTrapAbility:GetSpecialValueFloat("trap_max_charge_duration")
	if chargeTime == nil or chargeTime <= 0 then
		return TrapRules.CHARGE_TIME
	end
	return chargeTime
end
-- The live traps (records), dropping those not seen for TRAP_GONE seconds.
function X.LiveTrapRecords(now)
	local list = {}
	for key, record in pairs(trapState.records) do
		if now - record.last > TRAP_GONE then
			trapState.records[key] = nil
			trapState.logTimes["spring" .. key] = nil
			trapState.logTimes["skip" .. key] = nil
			-- trap-lost (live game 121): a trap that vanished without our spring order after it was hit. A lane mine
			-- lost to creeps blocks new mines near it for TrapRules.LOST_TIME (30 s).
			if not record.sprung and record.hit ~= nil then
				if record.kind == "mine" and record.hit == "creeps" then
					trapState.lost[#trapState.lost + 1] = { x = record.x, y = record.y, t = now }
				end
				X.TrapLog(
					nil,
					0,
					"trap-lost why=%s kind=%s lane=%s at=%.0f,%.0f age=%.0f",
					record.hit,
					record.kind,
					laneNames[record.lane] or "-",
					record.x,
					record.y,
					record.last - record.first
				)
			end
		else
			list[#list + 1] = record
		end
	end
	return list
end
function X.NoteTrap(minion, now)
	local location = minion:GetLocation()
	local key = string.format("%d:%d", math.floor(location.x / 25 + 0.5), math.floor(location.y / 25 + 0.5))
	local record = trapState.records[key]
	if record == nil then
		record = {
			key = key,
			x = location.x,
			y = location.y,
			z = location.z,
			first = now - TRAP_FIRST_SKIP,
			last = now,
			kind = "fight",
		}
		if
			trapState.pending ~= nil
			and now - trapState.pending.t <= 3
			and TrapRules.Dist(trapState.pending, record) <= 200
		then
			record.kind, record.lane = trapState.pending.kind, trapState.pending.lane
			record.creepDist, record.side = trapState.pending.creepDist, trapState.pending.side
			trapState.pending = nil
		end
		-- A chase or retreat trap (game 132 fix): its cast kind and how its spot was chosen, for the trap-spring line.
		local fight = trapState.fightPending
		if record.kind == "fight" and fight ~= nil and now - fight.t <= 3 and TrapRules.Dist(fight, record) <= 200 then
			record.cast, record.spot = fight.cast, fight.spot
			trapState.fightPending = nil
		end
		trapState.records[key] = record
		if record.kind == "mine" then
			local live = #X.LiveTrapRecords(now)
			local maxTraps = X.MaxTraps()
			-- creepDist: the mine's distance from the lane's creep path; why: off-path-centre or off-path-edge (the side).
			X.TrapLog(
				nil,
				0,
				"trap-mine lane=%s spot=%.0f,%.0f creepDist=%.0f why=off-path-%s n=%d max=%d spare=%d",
				laneNames[record.lane] or "?",
				record.x,
				record.y,
				X.LanePathDist(record.lane, record),
				record.side or "?",
				live,
				maxTraps,
				maxTraps - live
			)
		elseif record.kind == "anchor" then
			-- An anchor behind our T3 (rim = its lane): a Psionic Projection landing for the base defence.
			X.TrapLog(
				nil,
				0,
				"trap-mine kind=anchor rim=%s spot=%.0f,%.0f n=%d max=%d",
				laneNames[record.lane] or "?",
				record.x,
				record.y,
				#X.LiveTrapRecords(now),
				X.MaxTraps()
			)
		end
	end
	record.last = now
	return record
end
-- One trap's think: spring it with its own ability (templar_assassin_self_trap) when TrapRules.Spring says so.
-- selfTrapAbility: the trap's templar_assassin_self_trap (MinionThink's safe proxy).
function X.TrapThink(minion, selfTrapAbility)
	local now = DotaTime()
	local record = X.NoteTrap(minion, now)
	if not selfTrapAbility:IsFullyCastable() then
		return
	end
	local trapRadius = TrapRules.TRAP_RADIUS
	-- Heroes up to twice the radius: a dying trap also goes off on one about to walk in (distSoon within the radius).
	local nearbyEnemies = minion:GetNearbyHeroes(trapRadius * 2, true, BOT_MODE_NONE)
	local enemyCreeps = minion:GetNearbyLaneCreeps(trapRadius - 28, true)
	local nearbyAllies = minion:GetNearbyHeroes(800, false, BOT_MODE_NONE)
	local ourHeroes = minion:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	local farEnemies = minion:GetNearbyHeroes(1200, true, BOT_MODE_NONE)
	local taNear = bot:IsAlive() and GetUnitToUnitDistance(bot, minion) < 1200
	local allyNear = false
	for _, ally in pairs(nearbyAllies) do
		if ally ~= bot and Fu.IsValidHero(ally) then
			allyNear = true
			break
		end
	end
	local enemies, enemyHandles = {}, {}
	for _, enemy in pairs(nearbyEnemies) do
		if Fu.IsValidHero(enemy) then
			local soon = enemy:GetExtrapolatedLocation(TRAP_LOOK_AHEAD)
			local entry = {
				dist = GetUnitToUnitDistance(minion, enemy),
				distSoon = GetUnitToLocationDistance(minion, soon),
				low = X.IsEnemyRegenning({ enemy }),
				chased = false,
			}
			for _, ally in pairs(ourHeroes) do
				if Fu.IsValidHero(ally) then
					local allyDist = GetUnitToUnitDistance(ally, enemy)
					if entry.ourDist == nil or allyDist < entry.ourDist then
						entry.ourDist, entry.ourDistSoon = allyDist, GetUnitToLocationDistance(ally, soon)
					end
					if allyDist <= 1000 and (ally:GetAttackTarget() == enemy or Fu.IsChasingTarget(ally, enemy)) then
						entry.chased = true
					end
				end
			end
			enemies[#enemies + 1] = entry
			enemyHandles[#enemies] = enemy
			-- entered (game 132 fix): an enemy hero has stood inside this trap's radius (the trap-spring line).
			if entry.dist <= trapRadius - TrapRules.INSIDE_PAD then
				record.entered = true
			end
		end
	end
	-- heroHit: an enemy hero attacks the trap (else creeps hurt it: trap-lost why=creeps).
	local heroHit = false
	for _, enemy in pairs(farEnemies) do
		if Fu.IsValidHero(enemy) and enemy:GetAttackTarget() == minion then
			heroHit = true
			break
		end
	end
	local dying = minion:GetHealth() / minion:GetMaxHealth() < 0.6 or heroHit
	if not dying then
		for _, projectile in pairs(minion:GetIncomingTrackingProjectiles()) do
			if projectile.is_attack and GetUnitToLocationDistance(minion, projectile.location) < trapRadius then
				dying = true
				break
			end
		end
	end
	local creeps = 0
	for _, creep in pairs(enemyCreeps) do
		if creep:IsAlive() then
			creeps = creeps + 1
		end
	end
	if dying then
		record.hit = heroHit and "hero" or "creeps"
	end
	local push = taNear and (Fu.IsPushing(bot) or bot:GetActiveMode() == BOT_MODE_FARM)
	local maxTraps = X.MaxTraps()
	local age = now - record.first
	-- Escape traps stay on the map for spread (maintainer, live match 9142687804): no age-only retire. A never-entered
	-- escape is only sprung as stale when PickUselessTrap frees a slot at max_traps - RESERVE (or RestoreSpare at max).
	local spring, why, index, charged = TrapRules.Spring({
		age = age,
		chargeTime = X.TrapChargeTime(),
		kind = record.kind,
		enemies = enemies,
		taNear = taNear,
		allyNear = allyNear,
		dying = dying,
		heroHit = heroHit,
		creeps = creeps,
		push = push,
		spare = push and maxTraps - #X.LiveTrapRecords(now) >= TrapRules.RESERVE,
		retire = record.retire,
	})
	-- A lone-pick trap (#390, game 132 request): it also springs when the pick's target is inside and walks away from
	-- her or out of her attack range (TaHunt.ShouldSpring); the pick's end line says whether it was sprung on the target.
	local pick = bot._taPick
	if record.cast == "pick" and pick ~= nil then
		for i, enemy in ipairs(enemyHandles) do
			if enemy == pick.target then
				local soon = enemy:GetExtrapolatedLocation(TRAP_LOOK_AHEAD)
				local pickSpring, pickWhy = TaHunt.ShouldSpring({
					trapDist = enemies[i].dist,
					trapDistSoon = enemies[i].distSoon,
					taDist = GetUnitToUnitDistance(bot, enemy),
					taDistSoon = GetUnitToLocationDistance(bot, soon),
					attackRange = bot:GetAttackRange(),
					charged = charged,
				})
				if not spring and pickSpring then
					spring, why, index = true, "pick-" .. pickWhy, i
				end
				if spring then
					pick.trapHit = enemies[i].dist <= TrapRules.TRAP_RADIUS
				end
			end
		end
		pick.trapSprung = pick.trapSprung or spring
	end
	local enemyName = "-"
	if index ~= nil and enemyHandles[index] ~= nil then
		enemyName = string.gsub(enemyHandles[index]:GetUnitName(), "npc_dota_hero_", "")
	end
	if spring then
		minion:Action_UseAbility(selfTrapAbility)
		record.sprung = true
		X.TrapLog(
			"spring" .. record.key,
			3,
			"trap-spring age=%.1f why=%s enemy=%s charged=%s kind=%s cast=%s spot=%s entered=%s",
			age,
			why,
			enemyName,
			charged and "yes" or "no",
			record.kind,
			record.cast or "-",
			record.spot or "-",
			record.entered and "yes" or "no"
		)
	elseif (why == "charging" or why == "hold") and record.waitWhy ~= why then
		record.waitWhy = why
		X.TrapLog(nil, 0, "trap-wait age=%.1f why=%s enemy=%s kind=%s", age, why, enemyName, record.kind)
	elseif why == "creeps-only" or why == "hero-out" or why == "no-target" then
		-- Live game 121: both lane mines went off on creeps at age 0.6 and 1.6. A hurt trap with no enemy hero in
		-- reach is left to die (once per trap every 10 s).
		X.TrapLog(
			"skip" .. record.key,
			10,
			"trap-spring-skip why=%s age=%.1f kind=%s creeps=%d push=%s",
			why,
			age,
			record.kind,
			creeps,
			push and "yes" or "no"
		)
	end
end
-- Lane mines (#390): per lane, the lane front and the enemy's next living tower on that lane.
function X.NextEnemyTower(lane)
	for _, towerId in ipairs(laneTowers[lane] or {}) do
		local tower = GetTower(GetOpposingTeam(), towerId)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			return tower
		end
	end
	return nil
end
-- The lane's creep path: GetLocationAlongLane sampled every 0.025 of the lane (41 points, built once per lane).
function X.LanePath(lane)
	if lanePaths[lane] == nil then
		local path = {}
		for i = 0, 40 do
			local point = GetLocationAlongLane(lane, i / 40)
			path[#path + 1] = { x = point.x, y = point.y }
		end
		lanePaths[lane] = path
	end
	return lanePaths[lane]
end
-- Distance from a spot to the lane's creep path (-1 without a lane).
function X.LanePathDist(lane, spot)
	if lane == nil then
		return -1
	end
	return (TrapRules.PathDist(spot, X.LanePath(lane)))
end
function X.MineLanes()
	local lanes = {}
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local tower = X.NextEnemyTower(lane)
		lanes[#lanes + 1] = {
			lane = lane,
			front = GetLaneFrontLocation(GetTeam(), lane, 0),
			tower = tower ~= nil and tower:GetLocation() or nil,
			path = X.LanePath(lane),
		}
	end
	return lanes
end
-- Visible enemy creeps (not neutrals) within reach of a mine spot in cast range, with their velocity (from a 1 s
-- extrapolation) and acquisition range, for TrapRules.WaveClear.
function X.MineCreeps(castRange)
	local creeps = {}
	local reach = castRange + TrapRules.CREEP_SPEED * TrapRules.WAVE_PATH_TIME
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if creep ~= nil and not creep:IsNull() and creep:IsAlive() and GetUnitToUnitDistance(bot, creep) <= reach then
			local name = creep:GetUnitName()
			if string.find(name, "neutral") == nil then
				local location = creep:GetLocation()
				local soon = creep:GetExtrapolatedLocation(1.0)
				local acquire = TrapRules.CREEP_ACQUIRE.ranged
				if string.find(name, "siege") ~= nil then
					acquire = TrapRules.CREEP_ACQUIRE.siege
				elseif string.find(name, "melee") ~= nil then
					acquire = TrapRules.CREEP_ACQUIRE.melee
				end
				creeps[#creeps + 1] = {
					x = location.x,
					y = location.y,
					vx = soon.x - location.x,
					vy = soon.y - location.y,
					acquire = acquire,
				}
			end
		end
	end
	return creeps
end
function X.IsSpotPassable(spot)
	return IsLocationPassable(Vector(spot.x, spot.y, 0))
end
-- The live traps plus a lane or vision trap just ordered that has not shown up yet.
function X.TrapsAndPending(now)
	local traps = X.LiveTrapRecords(now)
	if trapState.pending ~= nil and now - trapState.pending.t <= 3 then
		traps[#traps + 1] = trapState.pending
	end
	return traps
end
-- trap-cast / trap-skip (#390): one line per cast with its spot and the distance to the nearest live trap, so a game
-- shows the spacing. kind: fight, chase, retreat, lane, vision.
function X.LogTrapCast(kind, spot, nearest, placed)
	local now = DotaTime()
	local live = #X.LiveTrapRecords(now)
	-- placed (chase and retreat traps, game 132 fix): spot=escape (on the escape path, lead seconds and ahead units in
	-- front of the enemy) or spot=ontarget (on the enemy: why rooted, stunned, slow or low).
	local suffix = ""
	if placed ~= nil then
		suffix = string.format(
			" spot=%s lead=%.1f ahead=%.0f why=%s",
			placed.kind,
			placed.lead or 0,
			placed.ahead or 0,
			placed.why or "-"
		)
	end
	X.TrapLog(
		nil,
		0,
		"trap-cast kind=%s at=%.0f,%.0f nearest=%.0f live=%d max=%d%s",
		kind,
		spot.x,
		spot.y,
		nearest == math.huge and -1 or nearest,
		live,
		X.MaxTraps(),
		suffix
	)
end
-- A fight, chase or retreat trap order at spot (a running enemy hero): only where no live trap already covers it
-- (TrapRules.SpotOk), else nothing is cast and trap-skip is logged (throttled, 5 s). placed: how the spot was chosen
-- (X.EscapeTrapSpot or on the target), kept in trapState.fightPending so the trap's record and its trap-spring line
-- carry it.
function X.FightTrap(kind, spot, placed)
	local now = DotaTime()
	local ok, nearest = TrapRules.SpotOk("fight", spot, X.TrapsAndPending(now))
	if not ok then
		X.TrapLog("skip" .. kind, 5, "trap-skip why=too-close kind=%s nearest=%.0f", kind, nearest)
		return false
	end
	X.LogTrapCast(kind, spot, nearest, placed)
	trapState.fightPending = { x = spot.x, y = spot.y, t = now, cast = kind, spot = placed and placed.kind or "-" }
	return true
end
-- Where a chased enemy runs when it is not moving steadily: its living lane towers and its Ancient.
function X.EnemyHomes()
	local homes = {}
	local enemyTeam = GetOpposingTeam()
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		for _, towerId in ipairs(laneTowers[lane]) do
			local tower = GetTower(enemyTeam, towerId)
			if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
				local location = tower:GetLocation()
				homes[#homes + 1] = { x = location.x, y = location.y }
			end
		end
	end
	local ancient = GetAncient(enemyTeam)
	if ancient ~= nil and not ancient:IsNull() then
		local location = ancient:GetLocation()
		homes[#homes + 1] = { x = location.x, y = location.y }
	end
	return homes
end
-- The chase or retreat trap spot on the enemy's escape path (game 132 fix, TrapRules.EscapeSpot): ahead of its steady
-- movement, else toward its nearest home away from our chaser (fromPos), or for a retreat trap toward Templar (fromPos).
-- Returns { at = Vector, kind = "escape", lead, ahead } or nil (trap-skip why=no-dir|range|blocked, 5 s throttle).
function X.EscapeTrapSpot(enemy, fromPos, castRange, castPoint, kind)
	local location = enemy:GetLocation()
	local enemyPos = { x = location.x, y = location.y }
	local from = { x = fromPos.x, y = fromPos.y }
	local dir, home = nil, nil
	if Fu.IsMoving(enemy) and enemy:GetMovementDirectionStability() > 0.9 then
		local soon = enemy:GetExtrapolatedLocation(1.0)
		dir = { x = soon.x - location.x, y = soon.y - location.y }
	elseif kind == "retreat" then
		home = from
	else
		home = TrapRules.EscapeHome(enemyPos, X.EnemyHomes(), from)
	end
	local myLocation = bot:GetLocation()
	local spot, ahead, lead = TrapRules.EscapeSpot(
		enemyPos,
		dir,
		home,
		enemy:GetCurrentMovementSpeed(),
		nil,
		castRange,
		{ x = myLocation.x, y = myLocation.y },
		X.IsSpotPassable,
		castPoint
	)
	if spot == nil then
		X.TrapLog("skipescape" .. kind, 5, "trap-skip why=%s kind=%s spot=escape", ahead, kind)
		return nil
	end
	return {
		at = Vector(spot.x, spot.y, location.z),
		kind = "escape",
		lead = lead,
		ahead = ahead,
		why = dir ~= nil and "moving" or "home",
	}
end
-- A lane or vision trap order: remember it, so the trap that appears there gets its kind. Vision traps keep
-- TrapRules.SPACING from every live trap (a lane mine was checked in ChooseMine); returns none when too close.
function X.TrapCast(kind, lane, spot, mine)
	local now = DotaTime()
	local ok, nearest = TrapRules.SpotOk(kind == "mine" and "mine" or "vision", spot, X.TrapsAndPending(now))
	if not ok then
		X.TrapLog(
			"skip" .. kind,
			5,
			"trap-skip why=too-close kind=%s nearest=%.0f",
			kind == "mine" and "lane" or kind,
			nearest
		)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local location = Vector(spot.x, spot.y, spot.z or bot:GetLocation().z)
	trapState.pending = {
		x = location.x,
		y = location.y,
		kind = kind,
		lane = lane,
		t = now,
		creepDist = mine and mine.creepDist,
		side = mine and mine.side,
	}
	X.LogTrapCast(kind == "mine" and "lane" or kind, location, nearest)
	return BOT_ACTION_DESIRE_HIGH, location
end
-- trap-skip for lane mines refused by the creep path, a lost mine or the enemy creeps (#390, live game 121), once per
-- lane and reason every 10 s. creepDist: the spot's distance from the creep path; creep: the nearest enemy creep.
function X.LogMineSkips(skips)
	for _, skip in ipairs(skips or {}) do
		X.TrapLog(
			"mineskip" .. tostring(skip.lane) .. skip.why,
			10,
			"trap-skip why=%s kind=lane lane=%s spot=%.0f,%.0f creepDist=%.0f creep=%.0f",
			skip.why,
			laneNames[skip.lane] or "?",
			skip.spot.x,
			skip.spot.y,
			skip.creepDist,
			skip.creep or -1
		)
	end
end
-- trap-spare: n = lane and vision traps (the budget's own, never above max - 2), live = every live trap.
function X.LogSpare(traps, live, maxTraps)
	local now = DotaTime()
	if live == trapState.spareLog.n and now - trapState.spareLog.t < 20 then
		return
	end
	trapState.spareLog.n, trapState.spareLog.t = live, now
	local placed = 0
	for _, trap in ipairs(traps) do
		if trap.kind ~= "fight" then
			placed = placed + 1
		end
	end
	X.TrapLog(nil, 0, "trap-spare n=%d live=%d max=%d spare=%d", placed, live, maxTraps, maxTraps - live)
end
-- Psionic Projection to defend (#390, maintainer, live game 7132d75, 74:30: "TA walk back to defend so far instead of
-- TP or use psionic projection to teleport to her trap"). Scepter, templar_assassin_trap_teleport (game files
-- 2026-12-11, npc_dota_hero_templar_assassin.txt): point order, cast point 0.2, channel 2 s, cooldown 10, mana 50.
-- In a defend mode she channels to a live trap within 1200 of a point of that lane (TrapRules.DefendProjection), and
-- keeps one anchor trap behind each of our T3s (TrapRules.ChooseAnchor, in ConsiderR) as a landing. Its own pending
-- (trapState.projection) and result line, so it works with or without #192's escape / engage projection.
local defendModeLanes = {
	[BOT_MODE_DEFEND_TOWER_TOP] = LANE_TOP,
	[BOT_MODE_DEFEND_TOWER_MID] = LANE_MID,
	[BOT_MODE_DEFEND_TOWER_BOT] = LANE_BOT,
}
local projectionAbility = nil
function X.ProjectionAbility()
	if projectionAbility == nil or projectionAbility:IsNull() then
		projectionAbility = bot:GetAbilityByName("templar_assassin_trap_teleport")
	end
	return projectionAbility
end
-- Our T3 spots by lane (trapState.t3, remembered once a T3 falls), and our Ancient's spot.
function X.OurRims()
	local team = GetTeam()
	local rims = {}
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local tower = GetTower(team, laneTowers[lane][3])
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local location = tower:GetLocation()
			trapState.t3[lane] = { x = location.x, y = location.y }
		end
		local spot = trapState.t3[lane]
		if spot ~= nil then
			rims[#rims + 1] = { lane = lane, x = spot.x, y = spot.y }
		end
	end
	local ancient = GetAncient(team)
	local ancientSpot = nil
	if ancient ~= nil and not ancient:IsNull() then
		local location = ancient:GetLocation()
		ancientSpot = { x = location.x, y = location.y }
	end
	return rims, ancientSpot
end
-- A ready TP (the TP slot 15, or Boots of Travel in the main slots).
function X.TeleportReady()
	for _, name in ipairs({ "item_tpscroll", "item_travel_boots", "item_travel_boots_2" }) do
		local slot = bot:FindItemSlot(name)
		if slot == 15 or slot >= 0 and slot <= 5 then
			local item = bot:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() and item:IsFullyCastable() then
				return true
			end
		end
	end
	return false
end
-- The points she defends on a lane: the rim (our T3 spot) once our T1 and T2 there are down, else our outermost living
-- tower there; and the enemy's lane front only when it is within DEFEND_FRONT_NEAR of that point, so a lane mine far up
-- the lane never becomes the landing. tpLand: where a ready TP toward the point lands.
local DEFEND_FRONT_NEAR = 2000
function X.DefendPoints(lane)
	local points = {}
	local outer = nil
	for i = 1, 2 do
		local tower = GetTower(GetTeam(), laneTowers[lane][i])
		if outer == nil and tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			outer = tower:GetLocation()
		end
	end
	if outer ~= nil then
		points[#points + 1] = { x = outer.x, y = outer.y, name = "tower" }
	else
		X.OurRims()
		local rim = trapState.t3[lane]
		if rim ~= nil then
			points[#points + 1] = { x = rim.x, y = rim.y, name = "rim" }
		end
	end
	local front = GetLaneFrontLocation(GetOpposingTeam(), lane, 0)
	if front ~= nil and points[1] ~= nil and TrapRules.Dist(front, points[1]) <= DEFEND_FRONT_NEAR then
		points[#points + 1] = { x = front.x, y = front.y, name = "front" }
	end
	if X.TeleportReady() then
		for _, point in ipairs(points) do
			local ok, landing = pcall(Fu.GetNearbyLocationToTp, Vector(point.x, point.y, 0))
			if ok and landing ~= nil then
				point.tpLand = { x = landing.x, y = landing.y }
			end
		end
	end
	return points
end
-- [SHy-TA] projection-skip, once per reason every 10 s, only while she is PROJECTION_MIN_DIST or more from every point.
function X.LogProjectionSkip(lane, points, decision)
	local far = math.huge
	for _, point in ipairs(points) do
		far = math.min(far, TrapRules.Dist(bot:GetLocation(), point))
	end
	if far <= TrapRules.PROJECTION_MIN_DIST then
		return
	end
	X.TrapLog(
		"projskip" .. decision.why,
		10,
		"projection-skip why=%s lane=%s dist=%.0f trapDist=%.0f point=%s",
		decision.why,
		laneNames[lane] or "?",
		far,
		decision.trapDist or -1,
		decision.point ~= nil and decision.point.name or "-"
	)
end
function X.ConsiderDefendProjection()
	local lane = defendModeLanes[bot:GetActiveMode()]
	local now = DotaTime()
	if
		lane == nil
		or not bot:HasScepter()
		or trapState.projection ~= nil
		or bot._trapTeleport ~= nil
		or now < (trapState.projectionRetryAt or -999)
		or now < (trapState.projectionCheckAt or -999)
		or bot:IsRooted()
		or not Fu.CanCastAbility(X.ProjectionAbility())
	then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	trapState.projectionCheckAt = now + 0.5
	local points = X.DefendPoints(lane)
	local traps = {}
	for _, record in ipairs(X.LiveTrapRecords(now)) do
		for _, point in ipairs(points) do
			if TrapRules.Dist(record, point) <= TrapRules.PROJECTION_TRAP_RADIUS then
				local location = Vector(record.x, record.y, record.z or 0)
				traps[#traps + 1] = {
					x = record.x,
					y = record.y,
					z = record.z,
					key = record.key,
					kind = record.kind,
					enemies = #Fu.GetLastSeenEnemiesNearLoc(location, TrapRules.PROJECTION_TRAP_RADIUS),
					allies = #Fu.GetAlliesNearLoc(location, TrapRules.PROJECTION_TRAP_RADIUS),
				}
				break
			end
		end
	end
	local location = bot:GetLocation()
	local decision = TrapRules.DefendProjection({
		ta = { x = location.x, y = location.y },
		points = points,
		traps = traps,
		enemyNear = #Fu.GetNearbyHeroes(bot, TrapRules.PROJECTION_SAFE_RADIUS, true, BOT_MODE_NONE),
	})
	if decision.act ~= "cast" then
		X.LogProjectionSkip(lane, points, decision)
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local trap = decision.trap
	return BOT_ACTION_DESIRE_HIGH, Vector(trap.x, trap.y, trap.z or location.z), decision, lane
end
-- Casts the defend projection when X.ConsiderDefendProjection says so; true when an order went out.
function X.DefendProjectionThink()
	local desire, target, decision, lane = X.ConsiderDefendProjection()
	if desire <= 0 then
		return false
	end
	trapState.projection = { at = DotaTime(), to = target, from = bot:GetLocation(), lane = lane }
	pcall(
		print,
		string.format(
			"[SHy-GRANTED] t=%.0f templar_assassin cast=templar_assassin_trap_teleport why=defend dist=%d hp=%.2f lane=%s point=%s pointDist=%d trapDist=%d",
			DotaTime(),
			math.floor(GetUnitToLocationDistance(bot, target)),
			hpRatio or 0,
			laneNames[lane] or "?",
			tostring(decision.point.name),
			math.floor(decision.dist),
			math.floor(decision.trapDist)
		)
	)
	bot:Action_ClearActions(false)
	bot:ActionQueue_UseAbilityOnLocation(X.ProjectionAbility(), target)
	return true
end
-- The defend projection's result (#192's line format): channelled= (seen channelling) and arrived= (channelled and
-- within 800 of the trap spot: #192's escape projection in game 7132d75, t=4249, moved 3048 and ended 523 from the trap
-- spot, so its 500 called a real teleport "not arrived"), measured 0.5 s after the last channelling frame so the move
-- has landed. Not arrived: no new defend projection for 15 s. Runs from TAConsiderTarget, before the cast gate, so it
-- sees the channel.
function X.WatchProjection()
	local pending = trapState.projection
	if pending == nil then
		return
	end
	local now = DotaTime()
	if bot:IsChanneling() then
		pending.channelled, pending.lastChannel = true, now
		return
	end
	if pending.channelled and now - pending.lastChannel < 0.5 or not pending.channelled and now - pending.at < 3 then
		return
	end
	trapState.projection = nil
	local distance = GetUnitToLocationDistance(bot, pending.to)
	local arrived = pending.channelled == true and distance <= 800
	if not arrived then
		trapState.projectionRetryAt = now + 15
	end
	pcall(
		print,
		string.format(
			"[SHy-GRANTED] t=%.0f templar_assassin trap-teleport-result why=defend channelled=%s arrived=%s dist=%d moved=%d lane=%s",
			now,
			tostring(pending.channelled == true),
			tostring(arrived),
			math.floor(distance),
			math.floor(GetUnitToLocationDistance(bot, pending.from)),
			laneNames[pending.lane] or "?"
		)
	)
end
function X.ConsiderR()
	if not psionicTrapAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if #runeLocations == 0 then
		for index, runeType in pairs(runeList) do
			local runeLocation = GetRuneSpawnLocation(runeType)
			runeLocations[index] = runeLocation
		end
	end
	if #neutralCamps == 0 then
		local spawners = GetNeutralSpawners()
		for index, spawner in pairs(spawners) do
			if spawner.team == GetTeam() and spawner.type ~= "small" and spawner.type ~= "medium" then
				neutralCamps[index] = spawner
			end
		end
	end
	local castRange = psionicTrapAbility:GetCastRange()
	local castPoint = psionicTrapAbility:GetCastPoint()
	local abilityLevel = psionicTrapAbility:GetLevel()
	if Fu.IsRetreating(bot) then
		local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(enemyHeroes) do
			if
				Fu.IsMoving(enemyHero)
				and bot:WasRecentlyDamagedByHero(enemyHero, 2.0)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
			then
				-- Retreat cover (game 132 fix): on the chaser's path toward her, lead seconds ahead of it, so it charges
				-- while the chaser walks in (it was the chaser's spot in 1 s).
				local spot = X.EscapeTrapSpot(enemyHero, bot:GetLocation(), castRange, castPoint, "retreat")
				if spot ~= nil and X.FightTrap("retreat", spot.at, spot) then
					return BOT_ACTION_DESIRE_MODERATE, spot.at
				end
			end
		end
	end
	local teamPlayers = GetTeamPlayers(GetTeam())
	for i = 1, #teamPlayers do
		local teammate = GetTeamMember(i)
		if Fu.IsValid(teammate) and Fu.IsGoingOnSomeone(teammate) then
			local allyTarget = Fu.GetProperTarget(teammate)
			if
				Fu.IsValidHero(allyTarget)
				and Fu.IsInRange(allyTarget, bot, castRange + 800)
				and not Fu.IsInRange(allyTarget, bot, bot:GetAttackRange())
				and Fu.CanCastOnNonMagicImmune(allyTarget)
			then
				-- Game 132 fix (maintainer, 13:21: "TA seems to cast trap on enemy instead of behind them where they may
				-- escape path"): on the enemy only while it cannot walk out (TrapRules.OnTarget), else on its escape path
				-- ahead (TrapRules.EscapeSpot); never on a running enemy's current spot.
				local onTarget, onWhy = TrapRules.OnTarget({
					rooted = allyTarget:IsRooted(),
					stunned = allyTarget:IsStunned() or allyTarget:IsHexed() or allyTarget:IsNightmared(),
					speed = allyTarget:GetCurrentMovementSpeed(),
					low = X.IsEnemyRegenning({ allyTarget }),
				})
				local targetLocation = allyTarget:GetLocation()
				if onTarget then
					if
						GetUnitToLocationDistance(bot, targetLocation) <= castRange
						and X.FightTrap("chase", targetLocation, { kind = "ontarget", why = onWhy, ahead = 0 })
					then
						return BOT_ACTION_DESIRE_HIGH, targetLocation
					end
				elseif Fu.IsRunning(allyTarget) then
					local spot = X.EscapeTrapSpot(allyTarget, teammate:GetLocation(), castRange, castPoint, "chase")
					if spot ~= nil and X.FightTrap("chase", spot.at, spot) then
						return BOT_ACTION_DESIRE_HIGH, spot.at
					end
				end
			end
		end
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	if
		lastTrapScanTime < DotaTime() - 1.0
		and #enemyHeroes == 0
		and not bot:WasRecentlyDamagedByAnyHero(3.0)
		and bot:GetActiveMode() ~= BOT_MODE_RETREAT
		and (trapState.pending == nil or DotaTime() - trapState.pending.t > 3)
	then
		-- #390: lane and vision traps only while two traps stay spare (live + 1 <= max_traps - 2), and only with no
		-- enemy hero within 1600 (the condition above), so a fight trap is always ready. Fight traps (retreat, an
		-- ally's chase above) may use the spare; with no enemy near and every slot taken, PickUselessTrap frees one
		-- again. No new order while the last one has not shown up yet (up to 3 s), so it keeps its kind.
		local now = DotaTime()
		trapState.pending = nil
		for i = #trapState.lost, 1, -1 do
			if now - trapState.lost[i].t >= TrapRules.LOST_TIME then
				table.remove(trapState.lost, i)
			end
		end
		local traps = X.LiveTrapRecords(now)
		local live = #traps
		local maxTraps = X.MaxTraps()
		local restoreKey = TrapRules.RestoreSpare(traps, live, maxTraps)
		if restoreKey ~= nil and trapState.records[restoreKey] ~= nil then
			local record = trapState.records[restoreKey]
			record.retire = true
			X.TrapLog(
				nil,
				0,
				"trap-retire why=spare kind=%s age=%.0f live=%d max=%d",
				record.kind,
				now - record.first,
				live,
				maxTraps
			)
		end
		local creeps = X.MineCreeps(castRange)
		-- Anchors first (#390; with the Scepter only, since without Psionic Projection they would only take the lane
		-- mines' budget): one trap behind each of our T3s, placed when she passes it with no enemy hero near.
		if bot:HasScepter() then
			local rims, ancient = X.OurRims()
			local anchor = TrapRules.ChooseAnchor({
				ta = bot:GetLocation(),
				castRange = castRange,
				rims = rims,
				ancient = ancient,
				traps = traps,
				live = live,
				maxTraps = maxTraps,
				passable = X.IsSpotPassable,
				creeps = creeps,
			})
			if anchor.act == "place" then
				return X.TrapCast("anchor", anchor.lane, anchor.spot)
			elseif anchor.why ~= "none" then
				X.TrapLog(
					"anchorskip" .. anchor.why,
					10,
					"trap-skip why=%s kind=anchor rim=%s live=%d max=%d",
					anchor.why,
					laneNames[anchor.lane] or "?",
					live,
					maxTraps
				)
			end
		end
		-- Lane mines next: the vision spots below would fill the budget otherwise.
		local mine = TrapRules.ChooseMine({
			ta = bot:GetLocation(),
			castRange = castRange,
			lanes = X.MineLanes(),
			traps = traps,
			live = live,
			maxTraps = maxTraps,
			passable = X.IsSpotPassable,
			creeps = creeps,
			lost = trapState.lost,
			now = now,
		})
		X.LogMineSkips(mine.skips)
		if mine.act == "place" then
			return X.TrapCast("mine", mine.lane, mine.spot, mine)
		elseif mine.act == "retire" then
			local record = trapState.records[mine.key]
			if record ~= nil and not record.retire then
				record.retire = true
				-- why=budget: PickUselessTrap at max_traps - RESERVE (live match 9142687804); not an 8s escape-miss.
				X.TrapLog(
					nil,
					0,
					"trap-retire why=budget kind=%s cast=%s spot=%s entered=%s age=%.0f live=%d max=%d",
					record.kind,
					record.cast or "-",
					record.spot or "-",
					record.entered and "yes" or "no",
					now - record.first,
					live,
					maxTraps
				)
			end
		end
		if not TrapRules.CanPlace(live, maxTraps) then
			X.LogSpare(traps, live, maxTraps)
			lastTrapScanTime = DotaTime()
			return BOT_ACTION_DESIRE_NONE, 0
		end
		for _, runeLocation in pairs(runeLocations) do
			if GetUnitToLocationDistance(bot, runeLocation) < castRange then
				if not IsLocationVisible(runeLocation) then
					return X.TrapCast("vision", nil, runeLocation)
				end
			end
		end
		for _, camp in pairs(neutralCamps) do
			if
				GetUnitToLocationDistance(bot, camp.location) < castRange
				and abilityLevel >= 2
				and (camp.type ~= "ancient" or botLevel >= 15)
			then
				if not IsLocationVisible(camp.location) then
					return X.TrapCast("vision", nil, camp.location)
				end
			end
		end
		if midTrapLocation ~= nil and abilityLevel >= 2 then
			if
				GetUnitToLocationDistance(bot, midTrapLocation) < castRange and not IsLocationVisible(midTrapLocation)
			then
				return X.TrapCast("vision", nil, midTrapLocation)
			end
		end
		if abilityLevel >= 3 then
			if topTowerLocation ~= nil then
				if
					GetUnitToLocationDistance(bot, topTowerLocation) < castRange
					and not IsLocationVisible(topTowerLocation)
				then
					return X.TrapCast("vision", nil, topTowerLocation)
				end
			end
			if bottomTowerLocation ~= nil then
				if
					GetUnitToLocationDistance(bot, bottomTowerLocation) < castRange
					and not IsLocationVisible(bottomTowerLocation)
				then
					return X.TrapCast("vision", nil, bottomTowerLocation)
				end
			end
		end
		lastTrapScanTime = DotaTime()
	end
	if bot:GetActiveMode() == BOT_MODE_ROSHAN and roshanLocation == nil then
		if Fu.IsRoshan(botTarget) then
			roshanLocation = botTarget:GetLocation()
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.TAConsiderTarget()
	-- The defend projection's result line (#390): here, because the cast gate in SkillsComplement skips the channel.
	X.WatchProjection()
	local bot = GetBot()
	if not Fu.IsRunning(bot) or bot:HasModifier("modifier_item_hurricane_pike_range") then
		return
	end
	local attackTarget = bot:GetAttackTarget()
	if not Fu.IsValidHero(attackTarget) then
		return
	end
	local attackRange = bot:GetAttackRange() + 40
	if attackRange > 1600 then
		attackRange = 1600
	end
	local enemiesInRange = Fu.GetNearbyHeroes(bot, attackRange, true, BOT_MODE_NONE)
	local newTarget = enemiesInRange[1]
	-- Review fix: this read nInAttackRangeWeakestEnemyHero, a global that is never set (always nil),
	-- so TA kept running after an out-of-range or untouchable target. Use the weakest attackable
	-- hero in range (same helper as Sniper's ConsiderTarget), else the nearest one.
	newTarget = Fu.GetAttackableWeakestUnit(bot, attackRange, true, true) or newTarget
	if
		Fu.IsValidHero(newTarget)
		and newTarget ~= attackTarget
		and Fu.CanBeAttacked(newTarget)
		and (GetUnitToUnitDistance(attackTarget, bot) > attackRange or Fu.HasForbiddenModifier(attackTarget))
	then
		if DotaTime() - (X.lastRetargetLog or -99) > 10 then
			X.lastRetargetLog = DotaTime()
			pcall(
				print,
				string.format(
					"[SHy-TA] t=%.0f retarget from=%s to=%s",
					DotaTime(),
					attackTarget:GetUnitName(),
					newTarget:GetUnitName()
				)
			)
		end
		bot:SetTarget(newTarget)
		return
	end
end
return X
