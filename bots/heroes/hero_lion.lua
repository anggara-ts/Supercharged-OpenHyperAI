-- Lion: skill build, item build, and ability use for this hero.
-- Accidental globals made file-local (#13): every bot shares one Lua state, so these were shared.
local botTarget
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local ManaGiftRules = require(GetScriptDirectory() .. "/lib/systems/mana_gift_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 10, 0 }, ["t20"] = { 10, 0 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } }
local tAllAbilityBuildList = { { 1, 3, 1, 2, 3, 6, 1, 1, 3, 3, 6, 2, 2, 2, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 90,593 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_blink",
	"item_glimmer_cape",
	"item_ultimate_scepter",
	"item_aeon_disk",
	"item_cyclone",
	"item_ultimate_scepter_2",
	"item_echo_sabre",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 144,831 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_blink",
	"item_glimmer_cape",
	"item_aghanims_shard",
	"item_aeon_disk",
	"item_cyclone",
	"item_ultimate_scepter_2",
	"item_echo_sabre",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 1,802 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_blink",
	"item_echo_sabre",
	"item_ultimate_scepter",
	"item_greater_crit",
	"item_ultimate_scepter_2",
	"item_aether_lens",
	"item_glimmer_cape",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 29,095 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_echo_sabre",
	"item_ultimate_scepter",
	"item_black_king_bar",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_silver_edge",
	"item_monkey_king_bar",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 2,830 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_blink",
	"item_echo_sabre",
	"item_ultimate_scepter",
	"item_black_king_bar",
	"item_ultimate_scepter_2",
	"item_aether_lens",
	"item_harpoon",
	"item_glimmer_cape",
	"item_aghanims_shard",
	"item_moon_shard",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade", "item_octarine_core", "item_hand_of_midas" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_mage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
-- Cast when cornered (retreating into 3+ enemies with no way out), before running further.
X["LastStandSpells"] = { { name = "lion_voodoo", kind = "unit" } }
X["bDefaultItem"] = true
function X.MinionThink(minionUnit)
	Minion.MinionThink(minionUnit)
end
local earthSpikeAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "lion")
local hexAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[2]), "sAbilityList[2]", "lion")
local manaDrainAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[3]), "sAbilityList[3]", "lion")
local fingerOfDeathAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "lion")
local talent4 = SafeAbility(bot:GetAbilityByName(sTalentList[4]), "sTalentList[4]", "lion")
-- Hex AoE talent is special_bonus_unique_lion_4 = sTalentList[7] (Valve data: Ability16; it adds
-- "radius" 250 to Voodoo). sTalentList[8] is lion_2, the Earth Spike +600 range talent.
local talent7 = SafeAbility(bot:GetAbilityByName(sTalentList[7]), "sTalentList[7]", "lion")
local earthSpikeDesire, earthSpikeLocation
local hexDesire, hexTarget
local manaDrainDesire, manaDrainTarget
local fingerDesire, fingerTarget
local aetherRange = 0
local lastEarthSpikeTime = -99
-- Mana for an ally (#48): one gift from its order to the end of the channel, { ally, name, at, allyMana, ownMana,
-- orders, duration, breakRange, walk, channelAt, seenAt, stopWhy }.
local manaGift = nil
local manaGiftFails, manaGiftWaitUntil = 0, -999
-- His search for an ally to give to: at (the last look), tracks (where the low ones stand, ManaGiftRules.Stand), still
-- (how long the one he picked had stood), walk (a human who walks), skipLogAt.
X.giftLook = { at = -999, tracks = {}, still = 0, walk = false, skipLogAt = -999 }
local botLevel, mpRatio, hpRatio, nearbyEnemies, nearbyAllies
function X.SkillsComplement()
	X.TrackManaGift()
	if X.ConsiderStopDrain() > 0 then
		bot:Action_ClearActions(true)
		return
	end
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	local context = AbilityContext.Build(bot)
	aetherRange = context.aetherRange
	botLevel = context.level
	mpRatio = context.mp
	hpRatio = context.hp
	botTarget = context.target
	nearbyEnemies = context.enemies
	nearbyAllies = context.allies
	manaDrainDesire, manaDrainTarget = X.ConsiderE()
	if manaDrainDesire > 0 then
		if manaDrainTarget:GetTeam() == bot:GetTeam() then
			X.StartManaGift(manaDrainTarget)
		else
			X.LogDrainTarget(manaDrainTarget)
		end
		bot:Action_ClearActions(false)
		bot:ActionQueue_UseAbilityOnEntity(manaDrainAbility, manaDrainTarget)
		return
	end
	fingerDesire, fingerTarget = X.ConsiderR()
	if fingerDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(fingerOfDeathAbility, fingerTarget)
		return
	end
	earthSpikeDesire, earthSpikeLocation = X.ConsiderQ()
	if earthSpikeDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(earthSpikeAbility, earthSpikeLocation)
		lastEarthSpikeTime = DotaTime()
		return
	end
	hexDesire, hexTarget = X.ConsiderW()
	if hexDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		-- ConsiderW returns a unit in every case now. Voodoo is UNIT_TARGET in the game files; in case
		-- the AoE talent turns it into a point cast at runtime, the order follows GetBehavior().
		local beh = hexAbility:GetBehavior()
		local pointOnly = Fu.CheckBitfieldFlag(beh, ABILITY_BEHAVIOR_POINT)
			and not Fu.CheckBitfieldFlag(beh, ABILITY_BEHAVIOR_UNIT_TARGET)
		if DotaTime() >= (bot._hexCastLogAt or -999) then
			bot._hexCastLogAt = DotaTime() + 30
			pcall(print, string.format("[SHy-LION] t=%.0f hex cast as %s", DotaTime(), pointOnly and "point" or "unit"))
		end
		if pointOnly then
			bot:ActionQueue_UseAbilityOnLocation(hexAbility, hexTarget:GetLocation())
		else
			bot:ActionQueue_UseAbilityOnEntity(hexAbility, hexTarget)
		end
		return
	end
end
-- One line per drain on an enemy hero (#48: no drain on an image). realDist is his distance to where the engine last saw
-- the real hero (seen= seconds ago): it does not come from our own illusion test, so it can show that test wrong.
function X.LogDrainTarget(target)
	local now = DotaTime()
	if not Fu.IsValidHero(target) or now - (bot._drainTargetLogAt or -99) < 3 then
		return
	end
	bot._drainTargetLogAt = now
	local info = GetHeroLastSeenInfo(target:GetPlayerID())
	local seen = info ~= nil and info[1] or nil
	print(
		string.format(
			"[SHy-LION] t=%.0f lion drain-target target=%s image=%s realDist=%.0f seen=%.1f dist=%.0f",
			now,
			(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			Fu.IsSuspiciousIllusion(target) and "yes" or "no",
			seen ~= nil and GetUnitToLocationDistance(target, seen.location) or -1,
			seen ~= nil and seen.time_since_seen or -1,
			GetUnitToUnitDistance(bot, target)
		)
	)
end
-- A hero's bot mode by name, for the gift's lines.
function X.GiftModeName(hero)
	return hero:IsBot() and RoamStats.ModeName(hero:GetActiveMode()) or "human"
end
-- Notes a gift at its first order; the order is sent again until the channel starts.
function X.StartManaGift(ally)
	if manaGift ~= nil then
		manaGift.orders = manaGift.orders + 1
		return
	end
	manaGift = {
		orders = 1,
		ally = ally,
		name = (string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
		at = DotaTime(),
		allyMana = ally:GetMana(),
		ownMana = bot:GetMana(),
		startMode = bot:GetActiveMode(),
		duration = manaDrainAbility:GetSpecialValueFloat("duration"),
		breakRange = manaDrainAbility:GetSpecialValueInt("break_distance"),
		walk = X.giftLook.walk,
	}
	print(
		string.format(
			"[SHy-LION] t=%.0f lion mana-gift ally=%s mana=%.0f/%.0f own=%.0f/%.0f dist=%.0f still=%.1f allyMode=%s walk=%s",
			manaGift.at,
			manaGift.name,
			manaGift.allyMana,
			ally:GetMaxMana(),
			manaGift.ownMana,
			bot:GetMaxMana(),
			GetUnitToUnitDistance(bot, ally),
			X.giftLook.still,
			X.GiftModeName(ally),
			manaGift.walk and "yes" or "no"
		)
	)
end
-- Follows a gift to its end and prints what the ally got (gained= also holds its own regeneration and casts) and why it
-- ended (ManaGiftRules.EndWhy). dist= is the ally's distance and mode= Lion's mode at the start / at the last look at the
-- channel, act= his action after it: they say what replaced a channel that ended with why=cut.
function X.TrackManaGift()
	if manaGift == nil then
		return
	end
	local now = DotaTime()
	-- On cooldown while he channels: this is Mana Drain (no mana cost), not a teleport.
	if bot:IsChanneling() and not manaDrainAbility:IsFullyCastable() then
		manaGift.channelAt = manaGift.channelAt or now
		manaGift.seenAt = now
		manaGift.mode = bot:GetActiveMode()
		if Fu.IsValidHero(manaGift.ally) then
			manaGift.dist = GetUnitToUnitDistance(bot, manaGift.ally)
		end
		return
	end
	if manaGift.channelAt == nil and now - manaGift.at < ManaGiftRules.START_SECONDS then
		return
	end
	local gift = manaGift
	manaGift = nil
	if gift.channelAt == nil then
		manaGiftWaitUntil = now + ManaGiftRules.RETRY_SECONDS
		if ManaGiftRules.Refused(gift) then
			manaGiftFails = manaGiftFails + 1
		end
	end
	local allyAlive = Fu.IsValidHero(gift.ally)
	local allyMana = allyAlive and gift.ally:GetMana() or gift.allyMana
	-- A dead Lion does not think: his channel ended when it was last seen, not at his first think after the respawn.
	local died = gift.channelAt ~= nil and now - gift.seenAt > 1
	local secs = gift.channelAt ~= nil and (died and gift.seenAt or now) - gift.channelAt or 0
	local why = ManaGiftRules.EndWhy({
		stopWhy = gift.stopWhy,
		channelled = gift.channelAt ~= nil,
		secs = secs,
		duration = gift.duration,
		allyAlive = allyAlive,
		allyShare = allyAlive and allyMana / math.max(1, gift.ally:GetMaxMana()) or 0,
		dist = allyAlive and GetUnitToUnitDistance(bot, gift.ally) or 0,
		breakRange = gift.breakRange,
		disabled = died or bot:IsStunned() or bot:IsHexed() or bot:IsSilenced(),
	})
	if ManaGiftRules.WalkedOff(gift.walk, why) then
		manaGiftWaitUntil = now + ManaGiftRules.RETRY_SECONDS
	end
	print(
		string.format(
			"[SHy-LION] t=%.0f lion mana-gift-end ally=%s channel=%s secs=%.1f gained=%.0f paid=%.0f why=%s orders=%d "
				.. "refused=%d dist=%.0f mode=%s/%s act=%s walk=%s",
			now,
			gift.name,
			gift.channelAt ~= nil and "yes" or "no",
			secs,
			allyMana - gift.allyMana,
			gift.ownMana - bot:GetMana(),
			why,
			gift.orders,
			manaGiftFails,
			gift.dist or -1,
			tostring(gift.startMode),
			tostring(gift.mode or bot:GetActiveMode()),
			tostring(bot:GetCurrentActionType()),
			gift.walk and "yes" or "no"
		)
	)
end
-- Says why an ally who is low on mana and in reach gets none: one line in SKIP_LOG_SECONDS.
function X.LogGiftSkip(why, ally)
	local now = DotaTime()
	if why == "looking" or now - X.giftLook.skipLogAt < ManaGiftRules.SKIP_LOG_SECONDS then
		return
	end
	X.giftLook.skipLogAt = now
	print(
		string.format(
			"[SHy-LION] t=%.0f lion mana-gift-skip why=%s ally=%s mana=%.0f/%.0f own=%.0f/%.0f dist=%.0f still=%.1f "
				.. "allyMode=%s mode=%s enemySeen=%.0f keep=%.0f",
			now,
			why,
			(string.gsub(ally.unit:GetUnitName(), "npc_dota_hero_", "")),
			ally.mana,
			ally.maxMana,
			bot:GetMana(),
			bot:GetMaxMana(),
			ally.dist,
			ally.still or -1,
			X.GiftModeName(ally.unit),
			X.GiftModeName(bot),
			ally.enemySeen or -1,
			X.GiftKeep()
		)
	)
end
-- Whether a bot carries out a human's order or backs off from a danger ping. It reads the state only: the order
-- module's own questions (ForBot) also end and log orders.
function X.IsUnderHumanOrder(hero)
	local state = require(GetScriptDirectory() .. "/lib/systems/human_orders").state
	local playerId = hero:GetPlayerID()
	local function obeys(order)
		local entry = order ~= nil and order.bots[playerId] or nil
		return entry ~= nil and entry.state == "obey"
	end
	return obeys(state.order) or obeys(state.danger)
end
-- The mana Lion keeps for himself: one Earth Spike and one Hex.
function X.GiftKeep()
	local keep = 0
	for _, ability in ipairs({ earthSpikeAbility, hexAbility }) do
		if ability:IsTrained() then
			keep = keep + (ability:GetManaCost() or 0)
		end
	end
	return keep
end
-- Whether this hero's Roshan take has begun: he committed (mode_roshan_generic.lua) or Roshan is his target. The walk to
-- the pit and the wait for the team are a quiet time (game 252, 44:13: the team gathered for 14 s, Sniper at 26% mana).
function X.IsRoshanTakeOn(hero)
	if not Fu.IsDoingRoshan(hero) then
		return false
	end
	local committed = hero._roshCommitUntil ~= nil and DotaTime() < hero._roshCommitUntil
	return committed or Fu.IsRoshan(Fu.GetProperTarget(hero))
end
-- What a hero of ours is at that comes before mana (ManaGiftRules.UrgentWhy), or nil. A human has no bot mode to read.
function X.GiftUrgentWhy(hero)
	if not hero:IsBot() then
		return nil
	end
	local mode = hero:GetActiveMode()
	return ManaGiftRules.UrgentWhy({
		order = X.IsUnderHumanOrder(hero),
		retreat = mode == BOT_MODE_RETREAT or Fu.IsRetreating(hero),
		dodge = mode == BOT_MODE_EVASIVE_MANEUVERS,
		attack = mode ~= BOT_MODE_TEAM_ROAM and Fu.IsGoingOnSomeone(hero),
		defend = Fu.IsDefending(hero),
		roshan = X.IsRoshanTakeOn(hero),
		-- Our Tormentor mode is mode_assemble_with_humans_generic.lua.
		tormentor = mode == BOT_MODE_ASSEMBLE_WITH_HUMANS or Fu.IsDoingTormentor(hero),
		roam = mode == BOT_MODE_TEAM_ROAM and Fu.GetProperTarget(hero) ~= nil,
	})
end
-- The allies in reach who are low on mana, emptiest first: { unit, mana, maxMana, dist }. With a gift ordered: its ally.
function X.GiftAllies(castRange, amount)
	local allies = {}
	for _, allyHero in pairs(manaGift ~= nil and { manaGift.ally } or nearbyAllies) do
		if
			allyHero ~= bot
			and Fu.IsValidHero(allyHero)
			and not Fu.IsMeepoClone(allyHero)
			and not Fu.IsSuspiciousIllusion(allyHero)
			and Fu.IsInRange(bot, allyHero, castRange)
		then
			allies[#allies + 1] = {
				unit = allyHero,
				mana = allyHero:GetMana(),
				maxMana = allyHero:GetMaxMana(),
				dist = GetUnitToUnitDistance(bot, allyHero),
			}
		end
	end
	return manaGift ~= nil and allies or ManaGiftRules.LowAllies(allies, amount)
end
-- Lion's place for ManaGiftRules.PlaceWhy, and our towers near him (ownTowers). An enemy in sight answers it alone.
function X.GiftPlace(enemyTowerCount)
	local place = { enemies = #nearbyEnemies, towers = enemyTowerCount, ownTowers = {} }
	if place.enemies > 0 or place.towers > 0 then
		return place
	end
	place.hit = bot:WasRecentlyDamagedByAnyHero(ManaGiftRules.HIT_SECONDS)
	place.hurt = bot:WasRecentlyDamagedByTower(2.0) or bot:WasRecentlyDamagedByCreep(2.0)
	place.fight = Fu.IsInTeamFight(bot, 1200)
	place.urgent = X.GiftUrgentWhy(bot)
	-- defend.lua Defend.GetBaseSiege, kept 10 s after the last sighting.
	local states = Fu.Utils.GameStates
	local siege = states ~= nil and states.baseSiege or nil
	place.baseSiege = siege ~= nil and DotaTime() - siege.at <= 10
	place.ownTowers = bot:GetNearbyTowers(1600, false) or {}
	if #place.ownTowers > 0 then
		for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
			local creepTarget = Fu.IsValid(creep) and creep:GetAttackTarget() or nil
			for _, tower in pairs(place.ownTowers) do
				place.towerSiege = place.towerSiege or creepTarget == tower
			end
		end
	end
	return place
end
-- Enemy heroes as { x, y, ago }: the ones in sight, or with lost where each living one was seen last.
function X.GiftEnemies(lost)
	local enemies = {}
	if not lost then
		for _, enemyHero in pairs(Fu.GetRealEnemyHeroes()) do
			local loc = enemyHero:GetLocation()
			enemies[#enemies + 1] = { x = loc.x, y = loc.y, ago = 0 }
		end
		return enemies
	end
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if seen ~= nil and seen.location ~= nil then
				enemies[#enemies + 1] = { x = seen.location.x, y = seen.location.y, ago = seen.time_since_seen or 999 }
			end
		end
	end
	return enemies
end
-- Why this ally gets nothing now, or nil: his own state (ManaGiftRules.AllyWhy), then the enemy heroes around Lion, around
-- him and at our towers near them. Where an enemy out of sight was seen last is read only when all the rest is fine.
function X.AllyGiftWhy(ally, range, ownTowers, leftShare)
	local unit = ally.unit
	ally.running = Fu.IsRunning(unit)
	local why = ManaGiftRules.AllyWhy({
		share = ally.mana / math.max(1, ally.maxMana),
		leftShare = leftShare,
		dist = ally.dist,
		range = range,
		running = ally.running,
		still = ally.still,
		watched = ally.watched,
		human = not unit:IsBot(),
		busy = unit:IsChanneling()
			or unit:IsInvulnerable()
			or unit:HasModifier("modifier_fountain_aura_buff")
			or not Fu.CanCastOnTargetAdvanced(unit),
		hit = unit:WasRecentlyDamagedByAnyHero(ManaGiftRules.HIT_SECONDS),
		urgent = X.GiftUrgentWhy(unit),
	})
	if why ~= nil then
		return why
	end
	local lionLoc, allyLoc = bot:GetLocation(), unit:GetLocation()
	local spots = {
		{ x = lionLoc.x, y = lionLoc.y, range = ManaGiftRules.SAFE_RANGE, why = "enemy" },
		{ x = allyLoc.x, y = allyLoc.y, range = ManaGiftRules.SAFE_RANGE, why = "ally-enemy" },
	}
	for _, tower in pairs(ownTowers) do
		local loc = tower:GetLocation()
		spots[#spots + 1] = { x = loc.x, y = loc.y, range = ManaGiftRules.TOWER_RANGE, why = "tower-enemy" }
	end
	why, ally.enemySeen = ManaGiftRules.EnemyWhy(spots, X.GiftEnemies(false))
	if why == nil then
		why, ally.enemySeen = ManaGiftRules.EnemyWhy(spots, X.GiftEnemies(true))
	end
	return why
end
-- Calls off a gift that does not channel yet: its order is taken back (Lion would walk after an ally who left) and not
-- sent again.
function X.DropManaGift(why)
	manaGift.stopWhy = why
	bot:Action_ClearActions(false)
end
-- The ally that gets mana now, or nil (#48; maintainer, 2026-12-25: "only to gift mana to low mana ally, when the
-- surrounding is safe and not in any urgency"). He looks twice a second. An order that did not become a channel is sent
-- again only after all of it was checked again; a reason that came up calls the gift off (while the order is queued or
-- cast, Fu.CanNotUseAbility skips this). Nothing tells the ally to stay.
function X.ConsiderManaGift(castRange, enemyTowerCount)
	local now, look = DotaTime(), X.giftLook
	if manaGift == nil then
		if now - look.at < ManaGiftRules.LOOK_SECONDS then
			return nil
		end
		look.at = now
	elseif manaGift.stopWhy ~= nil then
		return nil
	end
	local amount = ManaGiftRules.Amount(
		manaDrainAbility:GetSpecialValueInt("mana_per_second"),
		manaDrainAbility:GetSpecialValueInt("ally_pct"),
		manaDrainAbility:GetSpecialValueFloat("duration")
	)
	local allies = X.GiftAllies(castRange, amount)
	if #allies == 0 then
		if manaGift ~= nil then
			X.DropManaGift("ally-gone")
		end
		return nil
	end
	local place = nil
	local why = ManaGiftRules.OwnWhy({
		fails = manaGiftFails,
		wait = manaGiftWaitUntil - now,
		own = bot:GetMana(),
		keep = X.GiftKeep(),
		amount = amount,
	})
	if why == nil then
		-- Where they stand comes before the other reads: one that fails for a moment must not start the count again.
		for _, ally in ipairs(allies) do
			local loc = ally.unit:GetLocation()
			ally.still, ally.watched = ManaGiftRules.Stand(look.tracks, ally.unit:GetPlayerID(), loc.x, loc.y, now)
		end
		place = X.GiftPlace(enemyTowerCount)
		why = ManaGiftRules.PlaceWhy(place)
	end
	if why == nil then
		-- For an order sent again, one step of the ally is fine while the cast still reaches him.
		local range = manaGift ~= nil and castRange or math.min(castRange, ManaGiftRules.START_RANGE)
		local leftShare = (bot:GetMana() - amount) / math.max(1, bot:GetMaxMana())
		for _, ally in ipairs(allies) do
			local allyWhy = X.AllyGiftWhy(ally, range, place.ownTowers, leftShare)
			if allyWhy == nil then
				look.still, look.walk = ally.still, ManaGiftRules.Walks(ally)
				return ally.unit
			end
			why = why or allyWhy
		end
	end
	if manaGift ~= nil then
		X.DropManaGift(why)
	else
		X.LogGiftSkip(why, allies[1])
	end
	return nil
end
function X.ConsiderStopDrain()
	if manaGift ~= nil and manaGift.channelAt ~= nil and bot:IsChanneling() then
		local ally = manaGift.ally
		local allyAlive = Fu.IsValidHero(ally)
		manaGift.stopWhy = manaGift.stopWhy
			or ManaGiftRules.StopWhy({
				enemyNear = #Fu.GetEnemiesNearLoc(bot:GetLocation(), ManaGiftRules.STOP_RANGE) > 0
					or allyAlive and #Fu.GetEnemiesNearLoc(ally:GetLocation(), ManaGiftRules.STOP_RANGE) > 0,
				urgent = X.GiftUrgentWhy(bot),
				allyAlive = allyAlive,
				allyShare = allyAlive and ally:GetMana() / math.max(1, ally:GetMaxMana()) or 0,
			})
		return manaGift.stopWhy ~= nil and BOT_ACTION_DESIRE_HIGH or BOT_ACTION_DESIRE_NONE
	end
	if X.IsAbilityEChanneling() and Fu.IsRetreating(bot) then
		return BOT_ACTION_DESIRE_HIGH
	end
	-- An enemy hero (not the one drained) comes within 700 while Earth Spike or Hex is ready: the
	-- 5s channel blocked every other spell, so he kept draining a creep while being jumped.
	if X.IsAbilityEChanneling() and (earthSpikeAbility:IsFullyCastable() or hexAbility:IsFullyCastable()) then
		for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 700, true, BOT_MODE_NONE) or {}) do
			if
				Fu.IsValidHero(enemyHero)
				and not enemyHero:HasModifier("modifier_lion_mana_drain")
				and not Fu.IsSuspiciousIllusion(enemyHero)
			then
				if DotaTime() >= (bot._drainStopLogAt or -999) then
					bot._drainStopLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-LION] t=%.0f stop drain for %s",
							DotaTime(),
							(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", ""))
						)
					)
				end
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.IsAbilityEChanneling()
	if bot:IsChanneling() then
		local creeps = bot:GetNearbyCreeps(1200, true)
		for _, creep in pairs(creeps) do
			if creep:HasModifier("modifier_lion_mana_drain") then
				return true
			end
		end
		local enemies = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(enemies) do
			if enemyHero:HasModifier("modifier_lion_mana_drain") then
				return true
			end
		end
	end
	return false
end
function X.ConsiderQ()
	if not earthSpikeAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = earthSpikeAbility:GetLevel()
	local castRange = earthSpikeAbility:GetCastRange() + aetherRange + 20
	local width = earthSpikeAbility:GetSpecialValueInt("width")
	local castPoint = earthSpikeAbility:GetCastPoint()
	local manaCost = earthSpikeAbility:GetManaCost()
	-- datafeed: Earth Spike damage is the "damage" value (105/170/235/300); it has no AbilityDamage (read 0).
	local damage = earthSpikeAbility:GetSpecialValueInt("damage")
	local damageType = DAMAGE_TYPE_MAGICAL
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local enemiesInBonusRange = Fu.GetNearbyHeroes(bot, castRange + 200, true, BOT_MODE_NONE)
	local castLocation = nil
	for _, enemyHero in pairs(enemiesInBonusRange) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.WillMagicKillTarget(bot, enemyHero, damage, 5.0)
		then
			castLocation = enemyHero:GetLocation()
			return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-击杀" .. Fu.Chat.GetNormName(enemyHero)
		end
	end
	local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, width + 10, 0, 0)
	if aoe.count >= 3 then
		castLocation = aoe.targetloc
		return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-Aoe:" .. aoe.count
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = Fu.GetAoeEnemyHeroLocation(bot, castRange, width + 20, 2)
		if aoeLocation ~= nil then
			castLocation = aoeLocation
			return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-团控"
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange + 300)
		then
			if abilityLevel >= 2 or mpRatio > 0.68 or Fu.GetHP(botTarget) < 0.5 then
				local delay = castPoint + GetUnitToUnitDistance(bot, botTarget) / 1600
				castLocation = Fu.GetDelayCastLocation(bot, botTarget, castRange, 260, delay)
				if castLocation ~= nil then
					return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-攻击:" .. Fu.Chat.GetNormName(botTarget)
				end
			end
		end
	end
	if Fu.IsRetreating(bot) then
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValid(enemyHero)
				and (bot:WasRecentlyDamagedByHero(enemyHero, 5.0) or bot:GetActiveModeDesire() > 0.7)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
			then
				castLocation = enemyHero:GetLocation()
				return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-撤退:" .. Fu.Chat.GetNormName(enemyHero)
			end
		end
	end
	if Fu.IsFarming(bot) and abilityLevel >= 2 and Fu.GetManaAfter(manaCost) > 0.3 then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(castRange)
		if #neutralCreeps >= 3 then
			local creepAoe = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, width + 50, 0, 0)
			if creepAoe.count >= 2 then
				castLocation = creepAoe.targetloc
				return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-打钱:" .. creepAoe.count
			end
		end
		local laneCreeps = bot:GetNearbyLaneCreeps(castRange, true)
		if #laneCreeps >= 3 then
			local creepAoe = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, width + 50, 0, 0)
			if creepAoe.count >= 3 then
				castLocation = creepAoe.targetloc
				return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-Farm:" .. creepAoe.count
			end
		end
	end
	if
		(Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot))
		and Fu.IsAllowedToSpam(bot, manaCost)
		and abilityLevel >= 4
		and DotaTime() > 9 * 60
		and #nearbyAllies <= 2
		and #nearbyEnemies == 0
		and not bot:HasScepter()
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(1300, true)
		if
			#laneCreeps >= 5
			and Fu.IsValid(laneCreeps[1])
			and not laneCreeps[1]:HasModifier("modifier_fountain_glyph")
		then
			local creepAoe = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, width + 90, 0, 0)
			if creepAoe.count >= 3 then
				castLocation = creepAoe.targetloc
				return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-推线" .. creepAoe.count
			end
		end
	end
	if Fu.IsDoingRoshan(bot) and Fu.GetManaAfter(manaCost) > 0.3 then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(botTarget, bot, castRange) then
			castLocation = botTarget:GetLocation()
			return BOT_ACTION_DESIRE_HIGH, castLocation
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, castRange) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), ""
		end
	end
	if
		(#nearbyEnemies > 0 or bot:WasRecentlyDamagedByAnyHero(3.0))
		and (bot:GetActiveMode() ~= BOT_MODE_RETREAT or #nearbyAllies >= 2)
		and #enemiesInRange >= 1
		and botLevel >= 15
	then
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValid(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.IsInRange(bot, enemyHero, castRange)
			then
				castLocation = enemyHero:GetLocation()
				return BOT_ACTION_DESIRE_HIGH, castLocation, "Q-常规"
			end
		end
	end
	if Fu.IsFarming(bot) and Fu.GetManaAfter(manaCost) > 0.3 and abilityLevel >= 2 then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(castRange)
		if neutralCreeps ~= nil and #neutralCreeps >= 3 then
			local creepAoe = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, width + 50, 0, 0)
			if creepAoe.count >= 3 then
				return BOT_ACTION_DESIRE_HIGH, creepAoe.targetloc, "Q-Farm neutrals"
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderW()
	if not hexAbility:IsFullyCastable() or lastEarthSpikeTime > DotaTime() - 0.8 then
		return 0
	end
	local abilityLevel = hexAbility:GetLevel()
	local castRange = hexAbility:GetCastRange() + aetherRange
	local castPoint = hexAbility:GetCastPoint()
	local manaCost = hexAbility:GetManaCost()
	local damage = hexAbility:GetAbilityDamage()
	local damageType = DAMAGE_TYPE_MAGICAL
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local enemiesInBonusRange = Fu.GetNearbyHeroes(bot, castRange + 300, true, BOT_MODE_NONE)
	-- The "or talent7:IsTrained()" Linken's bypass is gone here and below: talent7 used to be the wrong talent
	-- (never trained), and whether the AoE hex gets past Linken's is not in the data.
	for _, enemyHero in pairs(enemiesInBonusRange) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnTargetAdvanced(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
		then
			if enemyHero:IsChanneling() then
				if talent7:IsTrained() then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-打断吟唱:" .. Fu.Chat.GetNormName(enemyHero)
				else
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-打断吟唱:" .. Fu.Chat.GetNormName(enemyHero)
				end
			end
			if enemyHero:IsCastingAbility() and Fu.IsInRange(bot, enemyHero, castRange + 50) then
				if talent7:IsTrained() then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-打断施法:" .. Fu.Chat.GetNormName(enemyHero)
				else
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-打断施法:" .. Fu.Chat.GetNormName(enemyHero)
				end
			end
		end
	end
	if Fu.IsInTeamFight(bot, 1200) and (#enemiesInBonusRange >= 2 or #nearbyAllies >= 3) then
		if talent7:IsTrained() then
			-- Unit-target even with the AoE talent: hex the castable hero nearest the cluster centre.
			local aoeLocation = Fu.GetAoeEnemyHeroLocation(bot, castRange, 250, 2)
			if aoeLocation ~= nil then
				local best, bestD = nil, 251
				for _, enemyHero in pairs(enemiesInRange) do
					if
						Fu.IsValidHero(enemyHero)
						and Fu.CanCastOnNonMagicImmune(enemyHero)
						and Fu.CanCastOnTargetAdvanced(enemyHero)
						and GetUnitToLocationDistance(enemyHero, aoeLocation) < bestD
					then
						best, bestD = enemyHero, GetUnitToLocationDistance(enemyHero, aoeLocation)
					end
				end
				if best ~= nil then
					return BOT_ACTION_DESIRE_HIGH, best, "W-团控"
				end
			end
		end
		local mostDangerousEnemy = nil
		local maxDamageToBot = 0
		for _, enemyHero in pairs(enemiesInBonusRange) do
			if
				Fu.IsValid(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not Fu.IsHardDisabled(enemyHero)
				and not Fu.IsTaunted(enemyHero)
			then
				local damageToBot = enemyHero:GetEstimatedDamageToTarget(false, bot, 3.0, DAMAGE_TYPE_PHYSICAL)
				if damageToBot > maxDamageToBot then
					maxDamageToBot = damageToBot
					mostDangerousEnemy = enemyHero
				end
			end
		end
		if mostDangerousEnemy ~= nil and Fu.IsInRange(bot, mostDangerousEnemy, castRange + 50) then
			if talent7:IsTrained() then
				return BOT_ACTION_DESIRE_HIGH,
					mostDangerousEnemy,
					"W-团战:" .. Fu.Chat.GetNormName(mostDangerousEnemy)
			else
				return BOT_ACTION_DESIRE_HIGH,
					mostDangerousEnemy,
					"W-团战:" .. Fu.Chat.GetNormName(mostDangerousEnemy)
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange + 150)
			-- A rooted or disarmed target (Frostbite) can still cast: Hex him; the cast guard times it to the root's end
			-- (#228, game 174).
			and not Fu.IsHardDisabled(botTarget)
			and not Fu.IsTaunted(botTarget)
		then
			if talent7:IsTrained() then
				return BOT_ACTION_DESIRE_HIGH, botTarget, "W-进攻:" .. Fu.Chat.GetNormName(botTarget)
			else
				return BOT_ACTION_DESIRE_HIGH, botTarget, "W-进攻:" .. Fu.Chat.GetNormName(botTarget)
			end
		end
	end
	if
		bot:WasRecentlyDamagedByAnyHero(3.0)
		and botLevel >= 10
		and bot:GetActiveMode() ~= BOT_MODE_RETREAT
		and #enemiesInRange >= 1
	then
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValid(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not Fu.IsTaunted(enemyHero)
				and not enemyHero:IsDisarmed()
			then
				if talent7:IsTrained() then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-保护自己:" .. Fu.Chat.GetNormName(enemyHero)
				else
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-保护自己"
				end
			end
		end
	end
	-- Ally save: hex the enemy hitting or chasing a retreating ally Lion can reach. Hex was only
	-- used for his own target, his own safety or in a team fight, never to peel for an ally.
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, castRange + 300, false, BOT_MODE_NONE) or {}) do
		if
			ally ~= bot
			and Fu.IsValidHero(ally)
			and not Fu.IsSuspiciousIllusion(ally)
			and Fu.IsRetreating(ally)
			and ally:WasRecentlyDamagedByAnyHero(2.0)
		then
			for _, enemyHero in pairs(enemiesInRange) do
				if
					Fu.IsValidHero(enemyHero)
					and (enemyHero:GetAttackTarget() == ally or Fu.IsChasingTarget(enemyHero, ally))
					and Fu.CanCastOnNonMagicImmune(enemyHero)
					and Fu.CanCastOnTargetAdvanced(enemyHero)
					and not Fu.IsDisabled(enemyHero)
					and not Fu.IsSuspiciousIllusion(enemyHero)
				then
					if DotaTime() >= (bot._hexSaveLogAt or -999) then
						bot._hexSaveLogAt = DotaTime() + 5
						pcall(
							print,
							string.format(
								"[SHy-LION] t=%.0f hex save %s from %s",
								DotaTime(),
								(string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
								(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", ""))
							)
						)
					end
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-save"
				end
			end
		end
	end
	if Fu.IsRetreating(bot) then
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValidHero(enemyHero)
				and (bot:WasRecentlyDamagedByHero(enemyHero, 4.0) or GetUnitToUnitDistance(bot, enemyHero) <= 600)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not Fu.IsTaunted(enemyHero)
				and not enemyHero:IsDisarmed()
			then
				if talent7:IsTrained() then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-撤退:" .. Fu.Chat.GetNormName(enemyHero)
				else
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "W-撤退:" .. Fu.Chat.GetNormName(enemyHero)
				end
			end
		end
	end
	if Fu.IsDoingRoshan(bot) and mpRatio > 0.6 then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:IsDisarmed()
		then
			if talent7:IsTrained() then
				return BOT_ACTION_DESIRE_HIGH, botTarget, "W-肉山:" .. Fu.Chat.GetNormName(botTarget)
			else
				return BOT_ACTION_DESIRE_HIGH, botTarget, "W-肉山"
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderE()
	if not manaDrainAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = manaDrainAbility:GetLevel()
	local castRange = manaDrainAbility:GetCastRange() + aetherRange
	local castPoint = manaDrainAbility:GetCastPoint()
	local manaCost = manaDrainAbility:GetManaCost()
	local damage = manaDrainAbility:GetAbilityDamage()
	local damageType = DAMAGE_TYPE_MAGICAL
	local duration = manaDrainAbility:GetSpecialValueFloat("duration")
	local drainAmount = manaDrainAbility:GetSpecialValueInt("mana_per_second") * duration
	local missingMana = bot:GetMaxMana() - bot:GetMana()
	local enemyTowers = bot:GetNearbyTowers(1000, true)
	if
		#nearbyEnemies == 0
		and #enemyTowers == 0
		and not Fu.IsRetreating(bot)
		and not bot:WasRecentlyDamagedByAnyHero(2.0)
		and (missingMana > drainAmount + bot:GetManaRegen() * duration + 50 or missingMana > 500)
	then
		local creeps = bot:GetNearbyCreeps(1600, true)
		for _, creep in pairs(creeps) do
			if
				Fu.IsValid(creep)
				and (creep:GetMana() > drainAmount * 0.8 or creep:GetMana() > 349)
				and Fu.CanCastOnNonMagicImmune(creep)
			then
				return BOT_ACTION_DESIRE_HIGH, creep, "E-补篮"
			end
		end
	end
	-- No illusion target: Mana Drain has not destroyed illusions since 7.38 (Valve's patch notes), it only held him still
	-- for 5 s. The hero targets below skip illusions through Fu.CanCastOnTargetAdvanced.
	local giftAlly = X.ConsiderManaGift(castRange, #enemyTowers)
	if giftAlly ~= nil then
		return BOT_ACTION_DESIRE_HIGH, giftAlly, "mana-gift"
	end
	if X.IsOtherAbilityFullyCastable() or abilityLevel <= 1 then
		return 0
	end
	if Fu.IsInTeamFight(bot, 1000) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsInRange(bot, enemyHero, castRange)
				and not enemyHero:HasModifier("modifier_lion_finger_of_death")
				and enemyHero:GetMana() > 200
				and Fu.CanCastOnMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and (not Fu.IsValidHero(botTarget) or not X.MayKillTarget(botTarget))
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "E-团战吸篮:" .. Fu.Chat.GetNormName(enemyHero)
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and not botTarget:HasModifier("modifier_lion_finger_of_death")
			and botTarget:GetMana() > 200
			and Fu.IsInRange(bot, botTarget, castRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and not Fu.IsDisabled(botTarget)
			and not X.MayKillTarget(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget, "E-抽篮:" .. Fu.Chat.GetNormName(botTarget)
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderR()
	if not fingerOfDeathAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = fingerOfDeathAbility:GetLevel()
	local splashRadius = 0
	local castRange = fingerOfDeathAbility:GetCastRange() + aetherRange
	if castRange > 1200 then
		castRange = 1200
	end
	local castPoint = fingerOfDeathAbility:GetCastPoint()
	local manaCost = fingerOfDeathAbility:GetManaCost()
	local damageBonus = X.GetAbilityRDamageBonus()
	local baseDamage = fingerOfDeathAbility:GetSpecialValueInt("damage") -- datafeed: 600/725/850 (same as the old 475 + 125 * abilityLevel)
	if bot:HasScepter() then
		-- datafeed: the Scepter adds AoE damage on the initial cast ("splash_radius"), not +100 damage, and
		-- there is no "splash_radius_scepter" value.
		splashRadius = fingerOfDeathAbility:GetSpecialValueInt("splash_radius")
	end
	local damage = baseDamage + damageBonus
	local damageType = DAMAGE_TYPE_MAGICAL
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local enemiesInBonusRange = Fu.GetNearbyHeroes(bot, castRange + 400, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(enemiesInBonusRange) do
		if Fu.IsValidHero(enemyHero) and X.CanCastAbilityROnTarget(enemyHero) then
			if Fu.WillMagicKillTarget(bot, enemyHero, damage, castPoint + 0.25) then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "R击杀" .. Fu.Chat.GetNormName(enemyHero)
			end
		end
	end
	if Fu.IsInTeamFight(bot, 600) or hpRatio < 0.4 and abilityLevel >= 2 then
		local weakestEnemy = nil
		local minHealth = 10000
		for _, enemyHero in pairs(enemiesInBonusRange) do
			if Fu.IsValid(enemyHero) and X.CanCastAbilityROnTarget(enemyHero) then
				local health = enemyHero:GetHealth()
				if health < minHealth then
					minHealth = health
					weakestEnemy = enemyHero
				end
			end
		end
		if weakestEnemy ~= nil and Fu.WillMagicKillTarget(bot, weakestEnemy, damage, castPoint + 0.25) then
			return BOT_ACTION_DESIRE_HIGH, weakestEnemy, "R团战" .. Fu.Chat.GetNormName(weakestEnemy)
		end
		if bot:HasScepter() then
			local enemiesInSplash = Fu.GetEnemyList(bot, castRange + splashRadius + 200)
			local maxHitCount = 1
			local bestSplashTarget = nil
			for _, enemyHero in pairs(enemiesInBonusRange) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.IsInRange(bot, enemyHero, castRange + 150)
					and not enemyHero:IsMagicImmune()
					and not enemyHero:IsInvulnerable()
				then
					local hitCount = 0
					for _, otherEnemy in pairs(enemiesInSplash) do
						if
							Fu.IsInRange(enemyHero, otherEnemy, splashRadius)
							and not otherEnemy:IsMagicImmune()
							and not otherEnemy:IsInvulnerable()
						then
							hitCount = hitCount + 1
						end
					end
					if hitCount > maxHitCount then
						maxHitCount = hitCount
						bestSplashTarget = enemyHero
					end
				end
			end
			if bestSplashTarget ~= nil and (maxHitCount >= 4 or maxHitCount >= 3 and hpRatio < 0.46) then
				return BOT_ACTION_DESIRE_HIGH, bestSplashTarget, "R团战Aoe:" .. Fu.Chat.GetNormName(bestSplashTarget)
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange + 200)
			and X.CanCastAbilityROnTarget(botTarget)
		then
			if
				Fu.WillMagicKillTarget(bot, botTarget, damage, castPoint + 0.25)
				or hpRatio < 0.2 and abilityLevel >= 2
			then
				return BOT_ACTION_DESIRE_HIGH, botTarget, "R打架" .. Fu.Chat.GetNormName(botTarget)
			end
		end
	end
	if Fu.IsRetreating(bot) and abilityLevel >= 2 and hpRatio < 0.3 and bot:WasRecentlyDamagedByAnyHero(3.0) then
		for _, enemyHero in pairs(enemiesInRange) do
			if Fu.IsValidHero(enemyHero) and X.CanCastAbilityROnTarget(enemyHero) then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "R死前大" .. Fu.Chat.GetNormName(enemyHero)
			end
		end
	end
	if
		bot:HasScepter()
		and (Fu.IsPushing(bot) or Fu.IsFarming(bot) or Fu.IsDefending(bot))
		and abilityLevel >= 3
		and #nearbyEnemies == 0
		and #nearbyAllies <= 2
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(1200, true)
		if #laneCreeps >= 5 and not laneCreeps[1]:HasModifier("modifier_fountain_glyph") then
			local maxHitCount = 4
			local bestCreep = nil
			for _, creep in pairs(laneCreeps) do
				local hitCount = Fu.GetNearbyAroundLocationUnitCount(true, false, splashRadius, creep:GetLocation())
				if hitCount > maxHitCount then
					bestCreep = creep
					maxHitCount = hitCount
				end
			end
			if bestCreep ~= nil then
				return BOT_ACTION_DESIRE_HIGH, bestCreep, "R-带线"
			end
		end
	end
	if Fu.IsDoingRoshan(bot) and Fu.GetManaAfter(manaCost) > 0.3 then
		if Fu.IsRoshan(botTarget) and Fu.GetHP(botTarget) > 0.2 and Fu.IsInRange(bot, botTarget, castRange) then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.GetAbilityRDamageBonus()
	-- Includes the talent once learned: special_bonus_unique_lion_8 "+20" is linked into "damage_per_kill"
	-- (7.42 npc_dota_hero_lion.txt); the talent's own "value" read 0 (#46).
	local damagePerKill = fingerOfDeathAbility:GetSpecialValueInt("damage_per_kill")
	local killCounterModifier = "modifier_lion_finger_of_death_kill_counter"
	local killCount = Fu.GetModifierCount(bot, killCounterModifier)
	return killCount * damagePerKill
end
function X.CanCastAbilityROnTarget(target)
	if
		Fu.CanCastOnTargetAdvanced(target)
		and not target:HasModifier("modifier_arc_warden_tempest_double")
		and not Fu.IsHaveAegis(target)
	then
		return Fu.CanCastOnNonMagicImmune(target)
	end
	return false
end
function X.IsOtherAbilityFullyCastable()
	return earthSpikeAbility:IsFullyCastable() or hexAbility:IsFullyCastable() or fingerOfDeathAbility:IsFullyCastable()
end
function X.MayKillTarget(target)
	if target:HasModifier("modifier_lion_finger_of_death") then
		return true
	end
	local damage = bot:GetEstimatedDamageToTarget(true, botTarget, 9.0, DAMAGE_TYPE_PHYSICAL)
	if Fu.CanKillTarget(botTarget, damage, DAMAGE_TYPE_PHYSICAL) then
		return true
	end
	return false
end
return X
