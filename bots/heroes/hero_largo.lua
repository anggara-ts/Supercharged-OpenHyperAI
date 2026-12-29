-- Largo: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local LargoRules = require(GetScriptDirectory() .. "/lib/systems/largo_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
-- Talents (#198). The game file's order (7.42 npc_dota_hero_largo.txt, Ability15-22): level 10 largo_1 / largo_2,
-- 15 largo_3 / largo_4, 20 largo_8 / largo_6, 25 largo_7 / largo_5. Skill.GetTalentBuild: { 0, 10 } takes a
-- tier's first talent, { 10, 0 } its second. Taken: 10 Catchy Lick regen (largo_2), 15 Lick range and pull
-- (largo_4), 20 two Lick charges (largo_8), 25 twice the Frogstomp stomps (largo_5). The song talents (20: Groovin'
-- armor aura, 25: +30% song effects) wait until a game proves the bots play the songs on the beat.
local tTalentTree = { ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 10, 0 } }
-- Catchy Lick maxed first, Frogstomp second, Croak of Genius last (Dotabuff most picked order).
local nAbilityBuildList = { 1, 2, 1, 2, 1, 6, 1, 2, 2, 3, 6, 3, 3, 3, 6 }
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTree)
local sRoleItemsBuyList = {}
-- Pos 4 and 5: no Boots of Travel, Guardian Greaves are the one pair of boots. The Shard comes before the Lotus Orb
-- (maintainer, live game 5282e6b): its Encore gives Largo every unit-target buff he puts on an ally (game files:
-- largo_encore_shard), so Croak of Genius, Glimmer Cape and the Lotus Orb that follows work on both of them; 1400 gold
-- against the Lotus's 3850 (items.txt).
-- Stratz 7.41f, week of 9 Nov 2026: pos 4, 7,677 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_enchanted_mango",
	"item_magic_wand",
	"item_ring_of_basilius",
	"item_arcane_boots",
	"item_holy_locket",
	"item_glimmer_cape",
	"item_mekansm",
	"item_aghanims_shard",
	"item_lotus_orb",
	"item_guardian_greaves",
	"item_force_staff",
	"item_solar_crest",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 5, 8,059 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_magic_stick",
	"item_double_branches",
	"item_enchanted_mango",
	"item_magic_wand",
	"item_ring_of_basilius",
	"item_arcane_boots",
	"item_holy_locket",
	"item_glimmer_cape",
	"item_mekansm",
	"item_aghanims_shard",
	"item_lotus_orb",
	"item_guardian_greaves",
	"item_force_staff",
	"item_solar_crest",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.41f, week of 9 Nov 2026: pos 3, 11,750 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_double_branches",
	"item_bracer",
	"item_soul_ring",
	"item_magic_wand",
	"item_phase_boots",
	"item_kaya_and_sange",
	"item_ultimate_scepter",
	"item_black_king_bar",
	"item_ultimate_scepter_2",
	"item_crellas_crozier",
	"item_sphere",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 2, 1,748 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_gauntlets",
	"item_quelling_blade",
	"item_magic_wand",
	"item_soul_ring",
	"item_phase_boots",
	"item_kaya_and_sange",
	"item_ultimate_scepter",
	"item_black_king_bar",
	"item_shivas_guard",
	"item_ultimate_scepter_2",
	"item_spirit_vessel",
	"item_phylactery",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 1 has 133 matches, built from pos 3 (10,828) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = sRoleItemsBuyList["pos_3"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_tank" }, { "item_power_treads", "item_quelling_blade" }
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local catchyLickAbility = SafeAbility(bot:GetAbilityByName("largo_catchy_lick"), "largo_catchy_lick", "largo")
local frogstompAbility = SafeAbility(bot:GetAbilityByName("largo_frogstomp"), "largo_frogstomp", "largo")
local croakOfGeniusAbility =
	SafeAbility(bot:GetAbilityByName("largo_croak_of_genius"), "largo_croak_of_genius", "largo")
local amphibianRhapsodyAbility =
	SafeAbility(bot:GetAbilityByName("largo_amphibian_rhapsody"), "largo_amphibian_rhapsody", "largo")
local fightSongAbility = SafeAbility(bot:GetAbilityByName("largo_song_fight_song"), "largo_song_fight_song", "largo")
local doubleTimeAbility = SafeAbility(bot:GetAbilityByName("largo_song_double_time"), "largo_song_double_time", "largo")
local goodVibrationsAbility =
	SafeAbility(bot:GetAbilityByName("largo_song_good_vibrations"), "largo_song_good_vibrations", "largo")
-- The innate Encore carries the Shard upgrade (repeat_buff 0, 1 with the Shard: datafeed hero_id=155).
local encoreAbility = SafeAbility(bot:GetAbilityByName("largo_encore"), "largo_encore", "largo")
local catchyLickDesire, catchyLickTarget, catchyLickReason
local frogstompDesire, frogstompLocation, frogstompReason, frogstompCount, frogstompTarget
local croakOfGeniusDesire, croakOfGeniusTarget, croakOfGeniusDamage, croakOfGeniusReason, croakOfGeniusDamageType
local isAttacking = false
local botTarget
local nearbyAllies, nearbyEnemies
local isGoingOnSomeone

-- Amphibian Rhapsody (#198). On: the modifier below is on Largo (not the button's toggle state). The songs:
-- Bullbelly Blitz = fight song, Island Elixir = good vibrations, Hotfeet Hustle = double time.
local RHAPSODY_MODIFIER = "modifier_largo_amphibian_rhapsody_self"
local GROOVIN_MODIFIER = "modifier_largo_groovin"
local songByKey = { fight = fightSongAbility, vibes = goodVibrationsAbility, time = doubleTimeAbility }
local rhapsody = {
	on = false,
	onAt = 0,
	anchor = 0,
	lastBeat = 0,
	lastReasonAt = 0,
	toggleOrderAt = -99,
	-- When the song last came on or went off (LargoRules.ToggleOrderReady: did the last toggle order take).
	flipAt = -99,
	first = "fight",
	second = nil,
	why = "none",
	pending = nil,
	strums = 0,
	hits = 0,
	reanchors = 0,
	noCast = 0,
	missStreak = 0,
	holdOwned = false,
	holdUntil = -99,
	stacks = 0,
	-- The last idle toggle-off, and what the song was for then (sinceIdle= on the toggle-on line: the on / off loop).
	idleOffAt = -999,
	lastSituation = nil,
}
-- X.ReadShard's last reading (hasShard= on the croak-cast line).
local shardRead =
	{ has = false, mod = false, kv = 0, item = "none", seenItem = false, latched = false, at = nil, logged = nil }

-- [SHy-LARGO] lines, at most one per `key` every `interval` seconds.
local logAt = {}
local function LogLargo(key, interval, fmt, ...)
	local now = DotaTime()
	if logAt[key] ~= nil and now - logAt[key] < interval then
		return
	end
	logAt[key] = now
	print(string.format("[SHy-LARGO] t=%.0f largo " .. fmt, now, ...))
end
local function ShortName(unit)
	if unit == nil or unit:IsNull() then
		return "none"
	end
	local name = string.gsub(unit:GetUnitName(), "^npc_dota_hero_", "")
	return (string.gsub(name, "^npc_dota_", ""))
end
local function Bool(value)
	return value and "yes" or "no"
end

function X.SkillsComplement()
	local now = DotaTime()
	X.ReadShard(now)
	local runeStealPending = X.CheckRuneSteal(now)
	local isSinging = X.TrackRhapsody(now)
	if runeStealPending then
		return
	end
	local canUseAbility = not Fu.CanNotUseAbility(bot)
	local canStrum = isSinging and X.CanStrum()
	if isSinging and not canStrum then
		-- He can't strum at all (a stun, Winter's Curse, a hex...): the silent-song clock waits for him.
		rhapsody.ableSince = nil
		X.LogStrumSkip(X.StrumBlockState(), "")
	end
	if not canUseAbility and not canStrum then
		return
	end
	isGoingOnSomeone = Fu.IsGoingOnSomeone(bot)
	isAttacking = Fu.IsAttacking(bot)
	botTarget = Fu.GetProperTarget(bot)
	nearbyAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	nearbyEnemies = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	-- While the song is on, the beat comes first: a Lick or Frogstomp order on the beat frame would cost a stack
	-- (and whether the basic abilities are hidden during the song is not known yet, see the rhapsody-on line).
	if canStrum and X.RhapsodyThink(now) then
		return
	end
	if not canUseAbility then
		return
	end
	croakOfGeniusDesire, croakOfGeniusTarget, croakOfGeniusDamage, croakOfGeniusReason, croakOfGeniusDamageType =
		X.ConsiderCroakOfGenius()
	if croakOfGeniusDesire > 0 then
		-- shrink=: an ally's buff loses 0.5s per mana spend (duration_reduction), Largo's own does not (datafeed 155).
		LogLargo(
			"croak",
			3,
			"croak-cast target=%s why=%s dmgType=%s dmg=%d level=%d shrink=%s hp=%.2f hasShard=%s",
			ShortName(croakOfGeniusTarget),
			croakOfGeniusReason or "?",
			croakOfGeniusDamageType or "self",
			croakOfGeniusDamage or 0,
			croakOfGeniusAbility:GetLevel(),
			croakOfGeniusTarget == bot and "no" or "0.5/spend",
			Fu.GetHP(croakOfGeniusTarget),
			Bool(shardRead.has)
		)
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnEntity(croakOfGeniusAbility, croakOfGeniusTarget)
		return
	end
	catchyLickDesire, catchyLickTarget, catchyLickReason = X.ConsiderCatchLick()
	-- A rune steal beats a Lick on a creep; a kill, save, dispel or chase Lick comes first.
	if
		(catchyLickDesire == 0 or catchyLickReason == "lick-lasthit" or catchyLickReason == "farm")
		and not isSinging
		and X.RuneStealThink(now)
	then
		return
	end
	if catchyLickDesire > 0 then
		LogLargo(
			"lick",
			2,
			"lick-cast target=%s why=%s dist=%d",
			ShortName(catchyLickTarget),
			catchyLickReason or "?",
			GetUnitToUnitDistance(bot, catchyLickTarget)
		)
		if catchyLickReason == "lick-lasthit" then
			X.LogLickLastHit(catchyLickTarget)
		end
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnEntity(catchyLickAbility, catchyLickTarget)
		return
	end
	frogstompDesire, frogstompLocation, frogstompReason, frogstompCount, frogstompTarget = X.ConsiderFrogstomp()
	if frogstompDesire > 0 then
		LogLargo(
			"frogstomp",
			3,
			"frogstomp why=%s target=%s count=%d dist=%d mp=%.2f",
			frogstompReason or "?",
			ShortName(frogstompTarget),
			frogstompCount or 0,
			GetUnitToLocationDistance(bot, frogstompLocation),
			Fu.GetMP(bot)
		)
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnLocation(frogstompAbility, frogstompLocation)
		return
	end
	if not isSinging then
		local rhapsodyDesire, rhapsodyWhy = X.ConsiderAmphibianRhapsody(now)
		if rhapsodyDesire > 0 then
			rhapsody.toggleOrderAt = now
			-- sinceIdle=: seconds since the last idle or silent toggle-off (a top-up right after one is the on / off loop);
			-- lastOff=: why the song went off last; lowestHero=: who the lowest is.
			local situation = rhapsody.lastSituation
			-- Its own throttle key: with one key for on and off, a toggle-on 0.5s after an off was not logged (games 081
			-- t=1243 and 083 t=3054: rhapsody-on with no toggle-on line before it).
			LogLargo(
				"toggle-on",
				1,
				"rhapsody-toggle on why=%s song=%s second=%s mana=%d stacks=%d lowest=%.2f lowestHero=%s missing=%d healers=%d mp=%.2f sinceIdle=%.1f lastOff=%s",
				rhapsodyWhy,
				rhapsody.first,
				tostring(rhapsody.second),
				bot:GetMana(),
				Fu.GetModifierCount(bot, GROOVIN_MODIFIER),
				situation.hurtHp,
				situation.hurtName,
				situation.missing,
				situation.healCount,
				situation.mpRatio,
				math.min(999, now - rhapsody.idleOffAt),
				rhapsody.lastOffWhy or "none"
			)
			bot:Action_UseAbility(amphibianRhapsodyAbility)
			return
		end
	end
end

-- A non-self core hero of ours near the location (Largo leaves such a creep to it in lane).
function X.IsOtherCoreNear(location, radius)
	for _, allyHero in pairs(Fu.GetAlliesNearLoc(location, radius)) do
		if allyHero ~= bot and Fu.IsValidHero(allyHero) and not allyHero:IsIllusion() and Fu.IsCore(allyHero) then
			return true
		end
	end
	return false
end

-- Debuffs a dispel lick takes off an ally: { modifier, when } (when: nil = always, or a check of the ally's state).
-- The stun only when the lick is a strong dispel: it is a basic dispel (strong_dispel 0 in the game KV, no talent
-- changes it) and a stun needs a strong dispel, so licking a stunned ally only moved it and wasted the cast.
local ALLY_DISPELS = {
	{ "modifier_bane_nightmare", nil },
	{ "modifier_axe_battle_hunger", "retreating" },
	{ "modifier_bristleback_viscous_nasal_goo", "running" },
	{ "modifier_earth_spirit_magnetize", "not-fighting" },
	{ "modifier_phoenix_fire_spirit_burn", "fighting" },
	{ "modifier_life_stealer_open_wounds", "retreating" },
	{ "modifier_faceless_void_time_dilation_slow", "fighting" },
	{ "modifier_warlock_fatal_bonds", nil },
	{ "modifier_arc_warden_flux", "retreating" },
	{ "modifier_venomancer_venomous_gale", "retreating" },
	{ "modifier_stunned", "strong-dispel" },
}
-- Debuffs that already stop the ally fighting: pulling it costs nothing.
local STOPS_FIGHTING = { modifier_bane_nightmare = true, modifier_stunned = true }
-- Enemy buffs a lick dispels (basic dispel). Ghost Shroud's buff is modifier_necrolyte_ghost_shroud_active since
-- 7.42 (server.dll; modifier_necrolyte_sadist_active is gone).
local ENEMY_DISPELS = {
	"modifier_earthshaker_enchant_totem",
	"modifier_legion_commander_overwhelming_odds",
	"modifier_legion_commander_press_the_attack",
	"modifier_ogre_magi_bloodlust",
	"modifier_shredder_reactive_armor_bomb",
	"modifier_ursa_overpower",
	"modifier_necrolyte_ghost_shroud_active",
	"modifier_pugna_decrepify",
	"modifier_warlock_shadow_word",
	"modifier_abaddon_aphotic_shield",
}
function X.AllyDispelModifier(allyHero, allyIsGoingOnSomeone, allyIsRetreating)
	-- A rooted ally that runs, or can't reach its target (game 071 23:10). Most roots are basic-dispellable; which
	-- ones are not is not checked here (unverified per root).
	if allyHero:IsRooted() and (allyIsRetreating or not allyIsGoingOnSomeone) then
		return "rooted"
	end
	for _, entry in ipairs(ALLY_DISPELS) do
		local name, when = entry[1], entry[2]
		if Fu.GetModifierTime(allyHero, name) > 2 then
			if
				when == nil
				or when == "retreating" and allyIsRetreating
				or when == "running" and Fu.IsRunning(allyHero)
				or when == "not-fighting" and not allyIsGoingOnSomeone
				or when == "fighting" and allyIsGoingOnSomeone
				or when == "strong-dispel" and catchyLickAbility:GetSpecialValueInt("strong_dispel") > 0
			then
				return name
			end
		end
	end
	return nil
end

-- Castable now, or (onceShown) castable once the song is off: game 071 showed Lick, Frogstomp and Croak hidden while
-- he sings (rhapsody-on lickHidden=yes stompHidden=yes croakHidden=yes), so Fu.CanCastAbility says no then.
function X.SpellReady(ability, onceShown)
	if Fu.CanCastAbility(ability) then
		return true
	end
	return onceShown == true
		and ability ~= nil
		and not ability:IsNull()
		and ability:IsTrained()
		and (
			ability:IsFullyCastable()
			or ability:GetCooldownTimeRemaining() <= 0 and bot:GetMana() >= ability:GetManaCost()
		)
end

-- The nearest enemy hero's distance to a spot (from the given enemy list), or math.huge.
local function NearestEnemyGap(location, enemies)
	local gap = math.huge
	for _, enemyHero in pairs(enemies) do
		if Fu.IsValidHero(enemyHero) then
			gap = math.min(gap, GetUnitToLocationDistance(enemyHero, location))
		end
	end
	return gap
end

-- The nearest enemy hero's distance (from the given list) to the ally now and to the spot a lick pulls it to
-- (pull_distance_ally toward Largo, at most up to Largo), math.huge when there is none, and that spot.
function X.PullGaps(allyHero, pullDistanceAlly, enemies)
	local allyLocation = allyHero:GetLocation()
	local distToMe = GetUnitToUnitDistance(allyHero, bot)
	local pulledLocation = allyLocation
	if distToMe > 1 then
		pulledLocation =
			Fu.GetXUnitsTowardsLocation2(allyLocation, bot:GetLocation(), math.min(pullDistanceAlly, distToMe))
	end
	return NearestEnemyGap(allyLocation, enemies), NearestEnemyGap(pulledLocation, enemies), pulledLocation
end

-- What LargoRules.EngageLickOk reads for an engage lick on this ally.
function X.EngageLickState(allyHero)
	local teamBreaking = false
	for _, other in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(other)
			and other ~= bot
			and not Fu.IsHumanPlayer(other)
			and Fu.IsRetreating(other)
			and Fu.GetHP(other) < LargoRules.ENGAGE_BREAK_HP
		then
			teamBreaking = true
			break
		end
	end
	local allyLocation = allyHero:GetLocation()
	return {
		meRetreating = Fu.IsRetreating(bot),
		allyHp = Fu.GetHP(allyHero),
		allyHit = allyHero:WasRecentlyDamagedByAnyHero(2.0),
		enemiesNearAlly = #Fu.GetEnemiesNearLoc(allyLocation, LargoRules.ENGAGE_RADIUS),
		alliesNearAlly = #Fu.GetAlliesNearLoc(allyLocation, LargoRules.ENGAGE_RADIUS),
		teamBreaking = teamBreaking,
	}
end

-- Whether one of the given enemy heroes is nearer to the ally than to Largo.
function X.EnemyNearerToAlly(allyHero, enemies)
	for _, enemyHero in pairs(enemies) do
		if
			Fu.IsValidHero(enemyHero)
			and GetUnitToUnitDistance(enemyHero, allyHero) < GetUnitToUnitDistance(enemyHero, bot)
		then
			return true
		end
	end
	return false
end

-- A save lick only on a bot ally, with no enemy hero near Largo, and when the pull (pull_distance_ally toward Largo)
-- takes the ally farther from the nearest enemy hero (LargoRules.SaveLickOk, game 081 35:07). Logs the verdict.
function X.SaveLickSafe(allyHero, pullDistanceAlly, enemiesNearAlly)
	local enemiesNearMe = #Fu.GetEnemiesNearLoc(bot:GetLocation(), LargoRules.SAVE_ENEMY_RADIUS)
	local allyGap, pulledGap = X.PullGaps(allyHero, pullDistanceAlly, enemiesNearAlly)
	local isHuman = Fu.IsHumanPlayer(allyHero)
	local ok, why = LargoRules.SaveLickOk(isHuman, enemiesNearMe, allyGap, pulledGap)
	-- human= / enemiesNearMe= / allyGap= / pulledGap=: the save is a bot ally pulled away from the enemy.
	LogLargo(
		ok and "lick-save" or "lick-skip",
		3,
		"%s target=%s why=%s human=%s enemiesNearMe=%d allyGap=%d pulledGap=%d",
		ok and "lick-save" or "lick-skip",
		ShortName(allyHero),
		ok and "safe" or why,
		Bool(isHuman),
		enemiesNearMe,
		math.min(9999, allyGap),
		math.min(9999, pulledGap)
	)
	return ok
end

function X.ConsiderCatchLick(onceShown)
	if not X.SpellReady(catchyLickAbility, onceShown) then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local castRange = catchyLickAbility:GetCastRange()
	local pullDistance = catchyLickAbility:GetSpecialValueInt("pull_distance")
	local pullDistanceAlly = catchyLickAbility:GetSpecialValueInt("pull_distance_ally")
	local damage = catchyLickAbility:GetSpecialValueInt("damage")
	local manaCost = catchyLickAbility:GetManaCost()
	local manaAfter = Fu.GetManaAfter(manaCost)
	local manaThreshold = Fu.GetManaThreshold(bot, manaCost, { frogstompAbility, croakOfGeniusAbility })
	for _, allyHero in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(allyHero)
			and bot ~= allyHero
			and Fu.IsInRange(bot, allyHero, pullDistanceAlly + 300)
			and not Fu.IsInRange(bot, allyHero, pullDistanceAlly * 0.8)
			and not Fu.IsDisabled(allyHero)
			and not Fu.IsSuspiciousIllusion(allyHero)
			and not Fu.IsRealInvisible(allyHero)
			and not allyHero:IsChanneling()
		then
			if Fu.IsGoingOnSomeone(allyHero) then
				local allyTarget = Fu.GetProperTarget(allyHero)
				if
					Fu.IsValidHero(allyTarget)
					and allyHero:IsFacingLocation(allyTarget:GetLocation(), 15)
					and GetUnitToUnitDistance(allyHero, allyTarget) > allyHero:GetAttackRange() + 50
					and GetUnitToUnitDistance(allyHero, allyTarget) < allyHero:GetAttackRange() + 700
					and not Fu.IsSuspiciousIllusion(allyTarget)
					and not allyTarget:IsFacingLocation(allyHero:GetLocation(), 40)
					and #nearbyAllies >= 3
				then
					local lineInfo =
						PointToLineDistance(allyTarget:GetLocation(), allyHero:GetLocation(), bot:GetLocation())
					local onLine = lineInfo and lineInfo.within and lineInfo.distance <= 600
					if not onLine then
						lineInfo =
							PointToLineDistance(bot:GetLocation(), allyHero:GetLocation(), allyTarget:GetLocation())
						onLine = lineInfo and lineInfo.within and lineInfo.distance <= 600
					end
					if onLine then
						-- An engage pull must bring the ally closer to its target (live game a725c4a ~16:20: Bloodseeker
						-- chasing Huskar was licked back and Huskar escaped).
						local distToMe = GetUnitToUnitDistance(allyHero, bot)
						local pulledLocation = Fu.GetXUnitsTowardsLocation2(
							allyHero:GetLocation(),
							bot:GetLocation(),
							math.min(pullDistanceAlly, distToMe)
						)
						local gapBefore = GetUnitToUnitDistance(allyHero, allyTarget)
						local gapAfter = GetUnitToLocationDistance(allyTarget, pulledLocation)
						if not LargoRules.EngagePullCloser(gapBefore, gapAfter) then
							LogLargo(
								"lick-skip-engage-pull",
								5,
								"lick-skip target=%s why=engage-pull-away gapBefore=%.0f gapAfter=%.0f",
								ShortName(allyHero),
								gapBefore,
								gapAfter
							)
						else
							-- No engage pull for a team that is breaking off (#198, live game 61:20: Bloodseeker at
							-- 46%, cornered, licked toward the enemy while Puck fled at 18%).
							local engage = X.EngageLickState(allyHero)
							local engageOk, engageWhy = LargoRules.EngageLickOk(engage)
							if engageOk then
								return BOT_ACTION_DESIRE_HIGH, allyHero, "ally-engage"
							end
							-- hp= / hit= (hit by a hero in 2s) / enemies= / allies= (heroes within 1200 of the ally) /
							-- breaking= (a bot ally near Largo retreats under 30%) / meRetreating=.
							LogLargo(
								"lick-skip-engage",
								5,
								"lick-skip ally=%s why=%s hp=%.2f hit=%s enemies=%d allies=%d breaking=%s meRetreating=%s",
								ShortName(allyHero),
								engageWhy,
								engage.allyHp,
								Bool(engage.allyHit),
								engage.enemiesNearAlly,
								engage.alliesNearAlly,
								Bool(engage.teamBreaking),
								Bool(engage.meRetreating)
							)
						end
					end
				end
			end
			local enemiesNearAlly = Fu.GetEnemiesNearLoc(allyHero:GetLocation(), 900)
			if
				Fu.IsRetreating(allyHero)
				and #enemiesNearAlly > 0
				and allyHero:IsFacingLocation(Fu.GetTeamFountain(), 30)
				and allyHero:DistanceFromFountain() > 1200
				and allyHero:WasRecentlyDamagedByAnyHero(5.0)
			then
				local lineInfo = PointToLineDistance(Fu.GetTeamFountain(), allyHero:GetLocation(), bot:GetLocation())
				if
					lineInfo
					and lineInfo.within
					and lineInfo.distance <= 600
					and X.SaveLickSafe(allyHero, pullDistanceAlly, enemiesNearAlly)
				then
					return BOT_ACTION_DESIRE_HIGH, allyHero, "ally-save"
				end
			end
			if Fu.IsStuck(allyHero) then
				return BOT_ACTION_DESIRE_HIGH, allyHero, "ally-unstuck"
			end
		end
		if
			Fu.IsValidHero(allyHero)
			and bot ~= allyHero
			and Fu.IsInRange(bot, allyHero, castRange)
			and not allyHero:IsMagicImmune()
			and not allyHero:IsIllusion()
			and not allyHero:IsChanneling()
			and not allyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and allyHero:WasRecentlyDamagedByAnyHero(2.0)
		then
			local allyIsGoingOnSomeone = Fu.IsGoingOnSomeone(allyHero)
			local allyIsRetreating = Fu.IsRetreating(allyHero)
			local debuff = X.AllyDispelModifier(allyHero, allyIsGoingOnSomeone, allyIsRetreating)
			-- No dispel that pulls a running ally, or one with an enemy hero nearer to it than to Largo, back toward
			-- the nearest enemy hero (#198, game 206 61:23: Puck at 15% fleeing ahead of Largo, licked back).
			local directionOk = true
			if debuff ~= nil then
				local enemiesNearAlly = Fu.GetEnemiesNearLoc(allyHero:GetLocation(), LargoRules.DISPEL_ENEMY_RADIUS)
				local allyGap, pulledGap, pulledLocation = X.PullGaps(allyHero, pullDistanceAlly, enemiesNearAlly)
				local fountain = Fu.GetTeamFountain()
				local homeDist = GetUnitToLocationDistance(allyHero, fountain)
				local pulledHomeDist = Fu.GetLocationToLocationDistance(pulledLocation, fountain)
				local directionWhy
				directionOk, directionWhy = LargoRules.DispelDirectionOk(
					allyIsRetreating,
					X.EnemyNearerToAlly(allyHero, enemiesNearAlly),
					allyGap,
					pulledGap,
					homeDist,
					pulledHomeDist
				)
				if not directionOk then
					-- allyGap= / pulledGap=: the nearest enemy hero to the ally now and after the pull (9999: none);
					-- home= / pulledHome=: its distance to our fountain now and after the pull.
					LogLargo(
						"lick-hold-pull",
						5,
						"lick-hold ally=%s debuff=%s why=%s allyGap=%d pulledGap=%d home=%d pulledHome=%d",
						ShortName(allyHero),
						debuff,
						directionWhy,
						math.min(9999, allyGap),
						math.min(9999, pulledGap),
						homeDist,
						pulledHomeDist
					)
				end
			end
			if debuff ~= nil and directionOk then
				-- No dispel that drags an ally fighting in range of its target out of that range (#198).
				local allyTarget = Fu.GetProperTarget(allyHero)
				local distToTarget = Fu.IsValidHero(allyTarget) and GetUnitToUnitDistance(allyHero, allyTarget) or nil
				if
					LargoRules.DispelPullOk(
						allyIsGoingOnSomeone,
						distToTarget,
						allyHero:GetAttackRange(),
						pullDistanceAlly,
						STOPS_FIGHTING[debuff] == true
					)
				then
					return BOT_ACTION_DESIRE_HIGH, allyHero, "ally-dispel:" .. string.gsub(debuff, "^modifier_", "")
				end
				LogLargo(
					"lick-hold",
					5,
					"lick-hold ally=%s debuff=%s distToTarget=%d range=%d",
					ShortName(allyHero),
					debuff,
					distToTarget or -1,
					allyHero:GetAttackRange()
				)
			end
		end
	end
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanBeAttacked(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.CanCastOnTargetAdvanced(enemyHero)
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			if
				Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "kill"
			end
			-- An enemy buff is dispelled at any HP of Largo's (it used to wait until Largo was under 90% HP).
			for _, buffName in ipairs(ENEMY_DISPELS) do
				if Fu.GetModifierTime(enemyHero, buffName) > 2 then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "enemy-dispel:" .. string.gsub(buffName, "^modifier_", "")
				end
			end
		end
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsInRange(bot, botTarget, pullDistance)
			and Fu.IsChasingTarget(bot, botTarget)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget, "chase"
		end
	end
	local nearbyCreeps = bot:GetNearbyCreeps(Min(castRange + 300, 1600), true)
	local lastHitCreep = X.LickLastHitCreep(nearbyCreeps, castRange, damage, manaCost)
	if lastHitCreep ~= nil then
		return BOT_ACTION_DESIRE_HIGH, lastHitCreep, "lick-lasthit"
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot) then
		if #nearbyAllies <= 2 and #nearbyEnemies == 0 and isAttacking and manaAfter > manaThreshold + 0.1 then
			local bestCreep = nil
			local bestDamageRatio = 0
			for _, creep in pairs(nearbyCreeps) do
				if
					Fu.IsValid(creep)
					and Fu.CanBeAttacked(creep)
					and not Fu.IsRoshan(creep)
					and not Fu.IsTormentor(creep)
					and not Fu.IsOtherAllysTarget(creep)
					and creep:GetHealth() > 0
				then
					local damageRatio = creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_MAGICAL) / creep:GetHealth()
					if damageRatio > bestDamageRatio then
						bestCreep = creep
						bestDamageRatio = damageRatio
					end
				end
			end
			if bestCreep then
				return BOT_ACTION_DESIRE_HIGH, bestCreep, "farm"
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end

-- Lick as a last hit (#198, maintainer 2026-12-29; the rule and the game values: LargoRules.LickLastHitOk). It replaced
-- the laning-phase-only "lane-lasthit" Lick (ranged creeps near an enemy hero), which had no save reserve. The lane or
-- neutral creep in cast range that the Lick's magical damage kills and his attack can't; a support leaves it to a core
-- of ours near the creep (#198: this called IsThereCoreInLocation, which never existed in Fu, and stopped the whole
-- think with a script error). Runs only while Lick is castable, on the creep list ConsiderCatchLick already has.
-- lickLastHit.creep / hp / dmg are what the lick-lasthit line prints when the cast goes out.
local lickLastHit = { at = -99, creep = nil, hp = 0, dmg = 0 }
function X.LickFightNear()
	if Fu.IsInTeamFight(bot, 1200) or isGoingOnSomeone and Fu.IsValidHero(botTarget) then
		return true
	end
	if bot:WasRecentlyDamagedByAnyHero(3.0) then
		return true
	end
	for _, allyHero in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsInRange(bot, allyHero, 1200)
			and allyHero:WasRecentlyDamagedByAnyHero(3.0)
		then
			return true
		end
	end
	return false
end
function X.LickLastHitCreep(nearbyCreeps, castRange, damage, manaCost)
	local bestCreep, bestHp, bestDamage = nil, 0, 0
	local attackDamage = bot:GetAttackDamage()
	local attackRange = bot:GetAttackRange()
	for _, creep in pairs(nearbyCreeps) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and Fu.IsInRange(bot, creep, castRange)
			and not Fu.IsRoshan(creep)
			and not Fu.IsTormentor(creep)
			and not creep:IsMagicImmune()
			and not Fu.IsOtherAllysTarget(creep)
		then
			local creepHp = creep:GetHealth()
			local killDamage = creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_MAGICAL)
			if
				killDamage >= creepHp
				and creepHp > bestHp
				and (Fu.IsCore(bot) or not X.IsOtherCoreNear(creep:GetLocation(), 650))
			then
				local attackCanKill = Fu.IsInRange(bot, creep, attackRange + 100)
					and creep:GetActualIncomingDamage(attackDamage, DAMAGE_TYPE_PHYSICAL) >= creepHp
				if not attackCanKill then
					bestCreep, bestHp, bestDamage = creep, creepHp, killDamage
				end
			end
		end
	end
	if bestCreep == nil then
		return nil
	end
	local now = DotaTime()
	-- The ultimate's start: TOGGLE_ON_BEATS strums of a song (25/35/45 mana, game files), once he has learned it.
	local songReserve = 0
	if amphibianRhapsodyAbility:IsTrained() then
		songReserve = math.max(fightSongAbility:GetManaCost(), 25) * LargoRules.TOGGLE_ON_BEATS
	end
	local ok, why = LargoRules.LickLastHitOk({
		creepHp = bestHp,
		killDamage = bestDamage,
		attackCanKill = false,
		retreating = Fu.IsRetreating(bot),
		fight = X.LickFightNear(),
		mana = bot:GetMana(),
		cost = manaCost,
		songReserve = songReserve,
		sinceLast = now - lickLastHit.at,
		cooldown = catchyLickAbility:GetCooldown(),
	})
	if not ok then
		LogLargo(
			"lick-lasthit-skip",
			10,
			"lick-lasthit-skip why=%s creep=%s hp=%d dmg=%d mana=%d reserve=%d",
			why,
			ShortName(bestCreep),
			bestHp,
			bestDamage,
			bot:GetMana(),
			LargoRules.LickReserve(manaCost, songReserve)
		)
		return nil
	end
	lickLastHit.creep, lickLastHit.hp, lickLastHit.dmg = bestCreep, bestHp, bestDamage
	lickLastHit.reserve = LargoRules.LickReserve(manaCost, songReserve)
	return bestCreep
end
-- The cast went out on the last-hit creep: start its cooldown clock and log it. heal= is the Full Belly regen a kill
-- gives (dispel_hp_regen x buff_duration, game files).
function X.LogLickLastHit(creep)
	if creep ~= lickLastHit.creep then
		return
	end
	lickLastHit.at = DotaTime()
	LogLargo(
		"lick-lasthit",
		2,
		"lick-lasthit creep=%s hp=%d dmg=%d mana=%d cost=%d reserve=%d heal=%d",
		ShortName(creep),
		lickLastHit.hp,
		lickLastHit.dmg,
		bot:GetMana(),
		catchyLickAbility:GetManaCost(),
		lickLastHit.reserve or 0,
		catchyLickAbility:GetSpecialValueFloat("dispel_hp_regen")
			* catchyLickAbility:GetSpecialValueFloat("buff_duration")
	)
end

-- Lick steals a power rune an enemy hero would reach first (#198, maintainer 2026-12-29; the rule and the game values:
-- LargoRules.RuneStealOk). The order is the ability on the rune's spot (the API has no cast-on-rune order). Lines:
-- `rune-steal try`, then 0.8s later `rune-steal missed why=no-cast` (the order never went out: no cooldown, no mana
-- spent) or, after a cast that went out, `rune-steal taken` (the rune is gone and a rune buff is on Largo) or
-- `rune-steal missed why=enemy|gone|still-up` (the enemy has a rune buff / the rune is gone with no buff on Largo,
-- e.g. an illusion rune, which gives none / the rune is still there after RUNE_STEAL_WATCH seconds).
local RUNE_STEAL_IDS = { RUNE_POWERUP_1, RUNE_POWERUP_2 }
local RUNE_STEAL_WATCH = 3
local RUNE_STEAL_CHECK = 0.25
-- The buffs a power rune puts on the hero that takes it (names as used in bots/lib/data/buff.lua and
-- ability_item_usage_generic.lua; modifier_rune_invis is not used elsewhere in the repo yet: unverified).
local RUNE_BUFFS = {
	"modifier_rune_doubledamage",
	"modifier_rune_haste",
	"modifier_rune_invis",
	"modifier_rune_regen",
	"modifier_rune_arcane",
	"modifier_rune_shield",
}
local runeSteal = { tries = 0, failures = 0, triedAt = -99, checkAt = -99, pending = nil, watch = nil }
local function HasRuneBuff(unit)
	if not Fu.IsValidHero(unit) then
		return false
	end
	for _, name in ipairs(RUNE_BUFFS) do
		if unit:HasModifier(name) then
			return true
		end
	end
	return false
end
-- The enemy hero heading for the spot that gets there soonest: it, its distance, its time (nil: none).
function X.RuneRacer(spot)
	local bestEnemy, bestDist, bestEta = nil, 0, nil
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local dist = GetUnitToLocationDistance(enemyHero, spot)
			if dist <= 300 or dist <= 1600 and enemyHero:IsFacingLocation(spot, 30) then
				local eta = dist / math.max(enemyHero:GetCurrentMovementSpeed(), 100)
				if bestEta == nil or eta < bestEta then
					bestEnemy, bestDist, bestEta = enemyHero, dist, eta
				end
			end
		end
	end
	return bestEnemy, bestDist, bestEta
end
function X.HeroHitNear()
	if bot:WasRecentlyDamagedByAnyHero(3.0) then
		return true
	end
	for _, allyHero in pairs(nearbyAllies or {}) do
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsInRange(bot, allyHero, 1200)
			and allyHero:WasRecentlyDamagedByAnyHero(3.0)
		then
			return true
		end
	end
	return false
end
-- Gives the order and returns true when a steal goes out. Cheapest checks first: with no enemy hero near, Lick on
-- cooldown, or the game's tries spent, this is a few table reads a think; the rune scan runs every RUNE_STEAL_CHECK.
function X.RuneStealThink(now)
	if
		runeSteal.pending ~= nil
		or runeSteal.failures >= LargoRules.RUNE_STEAL_FAILS
		or now - runeSteal.triedAt < LargoRules.RUNE_STEAL_HOLD
		or now - runeSteal.checkAt < RUNE_STEAL_CHECK
		or nearbyEnemies == nil
		or #nearbyEnemies == 0
	then
		return false
	end
	runeSteal.checkAt = now
	if not Fu.CanCastAbility(catchyLickAbility) then
		return false
	end
	local castRange = catchyLickAbility:GetCastRange()
	for _, runeId in ipairs(RUNE_STEAL_IDS) do
		if GetRuneStatus(runeId) == RUNE_STATUS_AVAILABLE then
			local spot = GetRuneSpawnLocation(runeId)
			local myDist = GetUnitToLocationDistance(bot, spot)
			if myDist <= castRange + 300 then
				local enemyHero, enemyDist, enemyEta = X.RuneRacer(spot)
				local runeType = GetRuneType(runeId)
				local manaCost = catchyLickAbility:GetManaCost()
				local songReserve = 0
				if amphibianRhapsodyAbility:IsTrained() then
					songReserve = math.max(fightSongAbility:GetManaCost(), 25) * LargoRules.TOGGLE_ON_BEATS
				end
				local ok, why = LargoRules.RuneStealOk({
					runeType = runeType,
					myDist = myDist,
					castRange = castRange,
					myEta = myDist / math.max(bot:GetCurrentMovementSpeed(), 100),
					enemyEta = enemyEta,
					retreating = Fu.IsRetreating(bot),
					heroHit = X.HeroHitNear(),
					mana = bot:GetMana(),
					cost = manaCost,
					songReserve = songReserve,
					sinceTry = now - runeSteal.triedAt,
					failures = runeSteal.failures,
				})
				if not ok then
					if enemyHero ~= nil and why ~= "mine-first" then
						LogLargo(
							"rune-steal-skip",
							10,
							"rune-steal skip why=%s rune=%d type=%d enemy=%s enemyDist=%d myDist=%d range=%d mana=%d",
							why,
							runeId,
							runeType,
							ShortName(enemyHero),
							enemyDist,
							myDist,
							castRange,
							bot:GetMana()
						)
					end
				else
					runeSteal.tries = runeSteal.tries + 1
					runeSteal.triedAt = now
					runeSteal.pending = {
						id = runeId,
						at = now,
						enemy = enemyHero,
						mana = bot:GetMana(),
						cost = manaCost,
						hadMine = HasRuneBuff(bot),
						hadTheirs = HasRuneBuff(enemyHero),
					}
					LogLargo(
						"rune-steal-try",
						0,
						"rune-steal try rune=%d type=%d enemy=%s enemyDist=%d myDist=%d range=%d n=%d",
						runeId,
						runeType,
						ShortName(enemyHero),
						enemyDist,
						myDist,
						castRange,
						runeSteal.tries
					)
					bot:Action_UseAbilityOnLocation(catchyLickAbility, spot)
					-- A mode's Think would replace the order with its walk before the 0.2s cast point (game files).
					bot._castHoldUntil =
						math.max(bot._castHoldUntil or now, now + catchyLickAbility:GetCastPoint() + 0.15)
					return true
				end
			end
		end
	end
	return false
end
-- The result 0.8s after the order (cast point 0.2 + pull_duration 0.3, game files); SkillsComplement casts nothing
-- else meanwhile, so the cooldown and mana read are the steal's own. Returns true while a try is pending.
function X.CheckRuneSteal(now)
	local watch = runeSteal.watch
	if watch ~= nil then
		local gone = GetRuneStatus(watch.id) ~= RUNE_STATUS_AVAILABLE
		-- A rune buff counts only when it was not there at the try (a rune taken earlier).
		local mine = HasRuneBuff(bot) and not watch.hadMine
		local theirs = HasRuneBuff(watch.enemy) and not watch.hadTheirs
		if gone or mine or theirs or now - watch.at >= RUNE_STEAL_WATCH then
			runeSteal.watch = nil
			local enemyDist = Fu.IsValidHero(watch.enemy) and GetUnitToLocationDistance(watch.enemy, watch.spot) or -1
			if mine then
				LogLargo(
					"rune-steal-end",
					0,
					"rune-steal taken rune=%d after=%.1f enemy=%s enemyDist=%d myDist=%d",
					watch.id,
					now - watch.at,
					ShortName(watch.enemy),
					enemyDist,
					GetUnitToLocationDistance(bot, watch.spot)
				)
			else
				LogLargo(
					"rune-steal-end",
					0,
					"rune-steal missed why=%s rune=%d after=%.1f enemy=%s enemyDist=%d myDist=%d",
					theirs and "enemy" or gone and "gone" or "still-up",
					watch.id,
					now - watch.at,
					ShortName(watch.enemy),
					enemyDist,
					GetUnitToLocationDistance(bot, watch.spot)
				)
			end
		end
	end
	local pending = runeSteal.pending
	if pending == nil then
		return false
	end
	if now - pending.at < 0.8 then
		return true
	end
	runeSteal.pending = nil
	local cooldown = catchyLickAbility:GetCooldownTimeRemaining()
	local manaSpent = pending.mana - bot:GetMana()
	if cooldown > 0 or manaSpent >= pending.cost * 0.6 then
		runeSteal.watch = {
			id = pending.id,
			at = pending.at,
			spot = GetRuneSpawnLocation(pending.id),
			enemy = pending.enemy,
			hadMine = pending.hadMine,
			hadTheirs = pending.hadTheirs,
		}
		return false
	end
	runeSteal.failures = runeSteal.failures + 1
	LogLargo(
		"rune-steal-end",
		0,
		"rune-steal missed why=no-cast rune=%d cd=%.1f manaSpent=%d status=%d enemy=%s fails=%d",
		pending.id,
		cooldown,
		manaSpent,
		GetRuneStatus(pending.id),
		ShortName(pending.enemy),
		runeSteal.failures
	)
	return false
end

function X.ConsiderFrogstomp(onceShown)
	if not X.SpellReady(frogstompAbility, onceShown) then
		return BOT_ACTION_DESIRE_NONE, 0, nil, 0
	end
	local castRange = frogstompAbility:GetCastRange()
	local radius = frogstompAbility:GetSpecialValueInt("radius")
	-- Datafeed hero_id=155: the froglings land after delay 0.5s (cast point 0.2s) and stomp every stomp_interval 1s
	-- (4-7 stomps) with a 0.1s ministun and a 12-30% slow inside radius 350.
	local landDelay = frogstompAbility:GetCastPoint() + frogstompAbility:GetSpecialValueFloat("delay")
	local manaCost = frogstompAbility:GetManaCost()
	local manaAfter = Fu.GetManaAfter(manaCost)
	local manaThreshold = Fu.GetManaThreshold(bot, manaCost, { catchyLickAbility, croakOfGeniusAbility })
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanBeAttacked(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and enemyHero:IsChanneling()
		then
			return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation(), "channel", 1
		end
	end
	-- Rooted (game 071 23:10): stomp the enemy hero in range that hits him.
	if bot:IsRooted() then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanBeAttacked(enemyHero)
				and Fu.IsInRange(bot, enemyHero, castRange)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
			then
				local targetLocation = Fu.GetCorrectLoc(enemyHero, landDelay)
				if GetUnitToLocationDistance(bot, targetLocation) <= castRange then
					return BOT_ACTION_DESIRE_HIGH, targetLocation, "rooted", 1, enemyHero
				end
			end
		end
	end
	-- Fights (#198): the spot that catches two or more heroes, else Largo's target where it will be when the froglings
	-- land (it used to wait for a disabled target or one moving at 250 or slower).
	if isGoingOnSomeone or Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius * 0.8, landDelay, 0)
		if aoeLocation.count >= 2 and GetUnitToLocationDistance(bot, aoeLocation.targetloc) <= castRange then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "fight-aoe", aoeLocation.count
		end
		if
			isGoingOnSomeone
			and Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local targetLocation = botTarget:GetLocation()
			if not Fu.IsDisabled(botTarget) then
				targetLocation = Fu.GetCorrectLoc(botTarget, landDelay)
			end
			if GetUnitToLocationDistance(bot, targetLocation) <= castRange then
				return BOT_ACTION_DESIRE_HIGH, targetLocation, "fight-target", 1, botTarget
			end
		end
	end
	if Fu.IsRetreating(bot) and not Fu.IsRealInvisible(bot) and Fu.IsRunning(bot) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanBeAttacked(enemyHero)
				and Fu.IsInRange(bot, enemyHero, radius * 2)
				and not Fu.IsInRange(bot, enemyHero, radius * 0.8)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and bot:WasRecentlyDamagedByHero(enemyHero, 3.0)
			then
				return BOT_ACTION_DESIRE_HIGH, (bot:GetLocation() + enemyHero:GetLocation()) / 2, "retreat", 1
			end
		end
	end
	-- Lane harass (#198, game 071: no Frogstomp on the laning enemy with full mana): spare mana, an enemy hero inside
	-- the cast range (800, datafeed hero_id=155), Largo not inside an enemy tower's range and not outnumbered.
	if Fu.IsInLaningPhase() or Fu.IsLaning(bot) then
		local harassLocation, harassCount, harassTarget = X.LaneStompSpot(castRange, radius, landDelay)
		if harassLocation ~= nil then
			local laneStompOk = LargoRules.LaneStompOk({
				mpRatio = Fu.GetMP(bot),
				manaAfterOk = manaAfter > manaThreshold,
				inEnemyTowerRange = X.IsInEnemyTowerRange(150),
				enemiesNear = #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200),
				alliesNear = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200),
				retreating = Fu.IsRetreating(bot),
			})
			if laneStompOk then
				return BOT_ACTION_DESIRE_HIGH, harassLocation, "harass", harassCount, harassTarget
			end
		end
	end
	local nearbyCreeps = bot:GetNearbyCreeps(Min(castRange + 300, 1600), true)
	if
		Fu.IsPushing(bot)
		and #nearbyAllies <= 2
		and isAttacking
		and manaAfter > manaThreshold
		and #nearbyEnemies == 0
	then
		for _, creep in pairs(nearbyCreeps) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and not Fu.IsRunning(creep) then
				local aoeLocation = bot:FindAoELocation(true, false, creep:GetLocation(), 0, radius, 0, 0)
				if aoeLocation.count >= 4 then
					return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "push", aoeLocation.count
				end
			end
		end
	end
	if Fu.IsDefending(bot) and isAttacking and manaAfter > manaThreshold then
		for _, creep in pairs(nearbyCreeps) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and not Fu.IsRunning(creep) then
				local aoeLocation = bot:FindAoELocation(true, false, creep:GetLocation(), 0, radius, 0, 0)
				if
					aoeLocation.count >= 4
					or aoeLocation.count >= 3 and string.find(creep:GetUnitName(), "upgraded")
				then
					return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "defend", aoeLocation.count
				end
			end
		end
	end
	if Fu.IsFarming(bot) and isAttacking and manaAfter > manaThreshold then
		for _, creep in pairs(nearbyCreeps) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and not Fu.IsRunning(creep) then
				local aoeLocation = bot:FindAoELocation(true, false, creep:GetLocation(), 0, radius, 0, 0)
				if
					aoeLocation.count >= 3
					or aoeLocation.count >= 2 and creep:IsAncientCreep()
					or aoeLocation.count >= 1 and creep:GetHealth() >= 550
				then
					return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "farm", aoeLocation.count
				end
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and isAttacking
			and manaAfter > manaThreshold
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "roshan", 1
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and isAttacking
			and manaAfter > manaThreshold
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "tormentor", 1
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0, nil, 0
end

-- Largo wants Croak of Genius on himself (#198): no buff yet, and he is singing, about to start a song, or starting a
-- Lick + Frogstomp combo on a hero. The buff cuts his mana costs by 15% for its whole 15-30s (mana_cost_reduction 15,
-- duration 15/20/25/30; "Duration is not reduced for Largo himself", datafeed hero_id=155).
function X.CroakSelfWanted()
	if bot:HasModifier("modifier_largo_croak_of_genius_buff") then
		return false
	end
	if bot:HasModifier(RHAPSODY_MODIFIER) then
		return true
	end
	if Fu.CanCastAbility(amphibianRhapsodyAbility) then
		local first = LargoRules.ChooseSongs(X.RhapsodySituation(amphibianRhapsodyAbility:GetSpecialValueInt("radius")))
		if first ~= nil then
			return true
		end
	end
	return isGoingOnSomeone
		and Fu.IsValidHero(botTarget)
		and Fu.IsInRange(bot, botTarget, 1000)
		and Fu.CanCastAbility(catchyLickAbility)
		and Fu.CanCastAbility(frogstompAbility)
end

-- Largo inside an enemy tower's attack range (+ margin): the tower's range plus both bounding radii.
function X.IsInEnemyTowerRange(margin)
	for _, tower in pairs(bot:GetNearbyTowers(1600, true)) do
		if Fu.IsValidBuilding(tower) then
			local towerRange = (tower:GetAttackRange() or 700) + tower:GetBoundingRadius() + bot:GetBoundingRadius()
			if GetUnitToUnitDistance(bot, tower) <= towerRange + margin then
				return true
			end
		end
	end
	return false
end

-- Where a lane-harass Frogstomp goes: the spot that catches two heroes, else the weakest enemy hero in range where it
-- will be when the froglings land. Returns location, count, target, or nil.
function X.LaneStompSpot(castRange, radius, landDelay)
	local target = nil
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanBeAttacked(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and (target == nil or Fu.GetHP(enemyHero) < Fu.GetHP(target))
		then
			target = enemyHero
		end
	end
	if target == nil then
		return nil, 0, nil
	end
	local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius * 0.8, landDelay, 0)
	if aoeLocation.count >= 2 and GetUnitToLocationDistance(bot, aoeLocation.targetloc) <= castRange then
		return aoeLocation.targetloc, aoeLocation.count, target
	end
	local targetLocation = Fu.IsDisabled(target) and target:GetLocation() or Fu.GetCorrectLoc(target, landDelay)
	if GetUnitToLocationDistance(bot, targetLocation) <= castRange then
		return targetLocation, 1, target
	end
	return nil, 0, nil
end

-- Basic abilities of the hero that deal magical or pure damage (trained, not passive): its kit's spell damage.
function X.SpellKitCount(hero)
	local count = 0
	for slot = 0, 5 do
		local ability = hero:GetAbilityInSlot(slot)
		if
			ability ~= nil
			and not ability:IsNull()
			and ability:IsTrained()
			and not ability:IsPassive()
			and not ability:IsHidden()
			and (ability:GetDamageType() == DAMAGE_TYPE_MAGICAL or ability:GetDamageType() == DAMAGE_TYPE_PURE)
		then
			count = count + 1
		end
	end
	return count
end

-- Does Largo have the Shard (#198 item 15)? Game 074: Shard bought at t=5002, but croak-cast why=self-upkeep (Shard
-- false) went on to t=6392. Fu.HasAghanimsShard reads modifier_item_aghanims_shard, and the bot API does not seem to
-- see that modifier: game 078, the human Leshrac's Shard left his stash at t=1684 (consumed), and the modifier list
-- ([SHy-HUMAN] mods add=, NumModifiers / GetModifierName) never showed it; game 017, Techies had the Shard barrel
-- and HasAghanimsShard stayed false. The API has HasScepter but no Shard call ([SHy-API] dump). Two more reads:
--   kv:      the Encore's repeat_buff, which the Shard turns from 0 to 1 (datafeed hero_id=155), the way Doom reads
--            can_target_ancient (whether the API applies the Shard to it is not proven: no Largo had a Scepter in
--            games 071-079 to show it for double_song);
--   latched: the Shard item was seen in one of his slots (a Shard bought away from the shop waits in the stash) and
--            is now in none of them and not on the courier, so it was consumed.
-- Read every 0.5s; the shard-read line says which source answered whenever the reading changes.
local SHARD_ITEM = "item_aghanims_shard"
function X.CourierHasShard()
	local courier = bot.theCourier
	if courier == nil then
		return false
	end
	local ok, found = pcall(function()
		for slot = 0, 8 do
			local item = courier:GetItemInSlot(slot)
			if item ~= nil and item:GetName() == SHARD_ITEM then
				return true
			end
		end
		return false
	end)
	return ok and found
end
function X.ReadShard(now)
	if shardRead.at ~= nil and now - shardRead.at < 0.5 then
		return shardRead.has
	end
	shardRead.at = now
	shardRead.mod = Fu.HasAghanimsShard(bot)
	shardRead.kv = encoreAbility:GetSpecialValueInt("repeat_buff") or 0
	local slot = bot:FindItemSlot(SHARD_ITEM)
	shardRead.item = (slot ~= nil and slot >= 0) and ("slot" .. slot) or "none"
	if shardRead.item ~= "none" then
		shardRead.seenItem = true
	elseif shardRead.seenItem and not shardRead.latched and not X.CourierHasShard() then
		shardRead.latched = true
	end
	shardRead.has = shardRead.mod or shardRead.kv > 0 or shardRead.latched
	local key = string.format(
		"%s/%s/%d/%s/%s",
		Bool(shardRead.has),
		Bool(shardRead.mod),
		shardRead.kv,
		shardRead.item,
		Bool(shardRead.latched)
	)
	if key ~= shardRead.logged then
		shardRead.logged = key
		LogLargo(
			"shard-read",
			0,
			"shard-read hasShard=%s mod=%s repeatBuff=%d item=%s latched=%s",
			Bool(shardRead.has),
			Bool(shardRead.mod),
			shardRead.kv,
			shardRead.item,
			Bool(shardRead.latched)
		)
	end
	return shardRead.has
end

function X.ConsiderCroakOfGenius()
	if not Fu.CanCastAbility(croakOfGeniusAbility) then
		return BOT_ACTION_DESIRE_NONE, nil, 0, nil, nil
	end
	local castRange = croakOfGeniusAbility:GetCastRange()
	-- The reverb only takes damage that spell amplification affects (datafeed 155), so not attacks: an ally cast goes
	-- to a spell-damage ally; any ally only with the Shard (Largo gets the buff too).
	local bestAlly, bestDamage, bestType = nil, 0, nil
	local bestSpellAlly, bestSpellDamage = nil, 0
	for _, allyHero in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(allyHero)
			and allyHero ~= bot
			and Fu.IsInRange(bot, allyHero, castRange + 300)
			and Fu.IsGoingOnSomeone(allyHero)
			and not allyHero:IsIllusion()
			and not allyHero:IsSilenced()
			and not allyHero:HasModifier("modifier_doom_bringer_doom_aura_enemy")
			and not allyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not allyHero:HasModifier("modifier_largo_croak_of_genius_buff")
			and not allyHero:HasModifier("modifier_silencer_curse_of_the_silent")
			and not allyHero:HasModifier("modifier_teleporting")
		then
			local allyTarget = Fu.GetProperTarget(allyHero)
			if
				Fu.IsValidHero(allyTarget)
				and Fu.CanBeAttacked(allyTarget)
				and not Fu.IsSuspiciousIllusion(allyTarget)
			then
				local magicDamage = allyHero:GetEstimatedDamageToTarget(true, allyTarget, 5.0, DAMAGE_TYPE_MAGICAL)
				local physicalDamage = allyHero:GetEstimatedDamageToTarget(true, allyTarget, 5.0, DAMAGE_TYPE_PHYSICAL)
				local isSpell = LargoRules.IsSpellDamageAlly(magicDamage, physicalDamage, X.SpellKitCount(allyHero))
				if isSpell and magicDamage > bestSpellDamage then
					bestSpellAlly, bestSpellDamage = allyHero, magicDamage
				end
				if magicDamage + physicalDamage > bestDamage then
					bestAlly, bestDamage = allyHero, magicDamage + physicalDamage
					bestType = isSpell and "magic" or "physical"
				end
			end
		end
	end
	local alone = true
	for _, allyHero in pairs(nearbyAllies) do
		if
			allyHero ~= bot
			and Fu.IsValidHero(allyHero)
			and not allyHero:IsIllusion()
			and Fu.IsInRange(bot, allyHero, 1200)
		then
			alone = false
			break
		end
	end
	local hasShard = shardRead.has
	-- A magic hero in cast range with no buff (for the Shard upkeep, no fight needed): the most magical / pure spells.
	local magicAlly, magicKit = nil, LargoRules.MAGIC_KIT - 1
	if hasShard then
		for _, allyHero in pairs(nearbyAllies) do
			if
				allyHero ~= bot
				and Fu.IsValidHero(allyHero)
				and not allyHero:IsIllusion()
				and Fu.IsInRange(bot, allyHero, castRange)
				and not allyHero:HasModifier("modifier_largo_croak_of_genius_buff")
				and not allyHero:HasModifier("modifier_teleporting")
			then
				local kit = X.SpellKitCount(allyHero)
				if kit > magicKit then
					magicAlly, magicKit = allyHero, kit
				end
			end
		end
	end
	local target, why = LargoRules.CroakTarget({
		level = croakOfGeniusAbility:GetLevel(),
		hasShard = hasShard,
		allyFighting = bestAlly ~= nil,
		spellAlly = bestSpellAlly ~= nil,
		selfHasBuff = bot:HasModifier("modifier_largo_croak_of_genius_buff"),
		selfWants = X.CroakSelfWanted(),
		alone = alone,
		magicAllyNear = magicAlly ~= nil,
		mpRatio = Fu.GetMP(bot),
	})
	if target == "ally" and why == "shard-upkeep" then
		return BOT_ACTION_DESIRE_HIGH, magicAlly, 0, why, "magic-kit"
	end
	if target == "ally" then
		if bestSpellAlly ~= nil then
			return BOT_ACTION_DESIRE_HIGH, bestSpellAlly, bestSpellDamage, why, "magic"
		end
		return BOT_ACTION_DESIRE_HIGH, bestAlly, bestDamage, why, bestType
	end
	if target == "self" then
		return BOT_ACTION_DESIRE_HIGH, bot, 0, why, "self"
	end
	return BOT_ACTION_DESIRE_NONE, nil, 0, nil, nil
end

function X.IsGoodToHeal(hero)
	return not hero:HasModifier("modifier_abaddon_borrowed_time")
		and not hero:HasModifier("modifier_doom_bringer_doom_aura_enemy")
		and not hero:HasModifier("modifier_ice_blast")
		and not hero:HasModifier("modifier_necrolyte_reapers_scythe")
		and hero:GetUnitName() ~= "npc_dota_hero_medusa"
		and hero:GetUnitName() ~= "npc_dota_hero_huskar"
end

-- What stops every strum now, for strum-skip why=.
function X.StrumBlockState()
	if not bot:IsAlive() then
		return "dead"
	end
	if bot:IsChanneling() then
		return "channeling"
	end
	if bot:HasModifier("modifier_winter_wyvern_winters_curse") then
		return "winters-curse"
	end
	if bot:IsStunned() then
		return "stunned"
	end
	if bot:IsHexed() then
		return "hexed"
	end
	if bot:IsNightmared() then
		return "nightmared"
	end
	if bot:IsSilenced() then
		return "silenced"
	end
	return "other"
end
-- strum-skip: at most one line per reason a second (a beat).
function X.LogStrumSkip(why, extra)
	LogLargo(
		"skip:" .. why,
		1,
		"strum-skip why=%s %s rooted=%s song=%s since-on=%.1f",
		why,
		extra or "",
		Bool(bot:IsRooted()),
		rhapsody.first,
		DotaTime() - rhapsody.onAt
	)
end

-- Strumming needs no free action slot or finished cast (the songs are instant, DOTA_ABILITY_BEHAVIOR_IMMEDIATE in
-- the game file), only a Largo who can cast at all. Not while channeling: the songs have no IGNORE_CHANNEL, a strum
-- would break a TP.
-- Winter's Curse: the heroes it curses are made to attack their frozen ally (datafeed hero_id=112), and no strum goes
-- out under it: games 073 t=2139-2143 and 074 t=842-844, strums with cast=no, then the song ended as no-cast. The
-- modifier is the one on the cursed heroes (game 074 t=839: [SHy-HUMAN] mods add=modifier_winter_wyvern_winters_curse
-- on Leshrac, gone at t=845). X.StrumBlockState names it for strum-skip.
function X.CanStrum()
	return bot:IsAlive()
		and not bot:IsChanneling()
		and not bot:HasModifier("modifier_winter_wyvern_winters_curse")
		and not bot:IsStunned()
		and not bot:IsSilenced()
		and not bot:IsHexed()
		and not bot:IsNightmared()
end

-- Why a song can't be strummed now, or nil.
function X.SongBlockReason(song, manaNeeded)
	if song == nil or song:IsNull() then
		return "nil"
	end
	if song:GetCooldownTimeRemaining() > 0 then
		return "cooldown"
	end
	if bot:GetMana() < (manaNeeded or song:GetManaCost()) then
		return "mana"
	end
	return nil
end

-- What the songs could do now (LargoRules.ChooseSongs' input). Largo counts as an ally of his own.
-- singing: the song is on now (the top-up then keeps going on the looser bars, LargoRules.TopUpWanted).
function X.RhapsodySituation(radius, singing)
	local situation = {
		singing = singing == true,
		enemies = 0,
		fighting = isGoingOnSomeone or Fu.IsInTeamFight(bot, 1200),
		hurtHp = 1,
		escaping = false,
		chasing = false,
		objective = false,
		double = amphibianRhapsodyAbility:GetSpecialValueInt("double_song") > 0,
		-- The group's heal need (game 071 ~26:00): missing HP of the healable heroes in the radius, how many of them
		-- miss HP, how many are under 65%, what one strum heals each (heal_burst 30/55/80, datafeed hero_id=155).
		missing = 0,
		healCount = 0,
		under65 = 0,
		healPerStrum = goodVibrationsAbility:GetSpecialValueInt("heal_burst"),
		mpRatio = Fu.GetMP(bot),
		-- Seconds since the last idle or silent toggle-off: a new top-up waits LargoRules.TOP_UP_REST.
		sinceRestOff = DotaTime() - rhapsody.idleOffAt,
		-- Who the lowest is (lowestHero= on the toggle lines: Largo himself hit by a camp, or an ally walking in).
		hurtName = "none",
	}
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, radius)
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			situation.enemies = situation.enemies + 1
		end
	end
	local allies = {}
	local hasSelf = false
	for _, allyHero in pairs(nearbyAllies) do
		allies[#allies + 1] = allyHero
		hasSelf = hasSelf or allyHero == bot
	end
	if not hasSelf then
		allies[#allies + 1] = bot
	end
	for _, allyHero in ipairs(allies) do
		if
			Fu.IsValidHero(allyHero)
			and (allyHero == bot or Fu.IsInRange(bot, allyHero, radius))
			and not allyHero:IsIllusion()
			and not allyHero:HasModifier("modifier_teleporting")
		then
			local allyHp = Fu.GetHP(allyHero)
			if X.IsGoodToHeal(allyHero) then
				if allyHp < situation.hurtHp then
					situation.hurtHp = allyHp
					situation.hurtName = ShortName(allyHero)
				end
				if allyHp < 0.95 then
					situation.missing = situation.missing + allyHero:GetMaxHealth() - allyHero:GetHealth()
					situation.healCount = situation.healCount + 1
				end
				if allyHp < 0.65 then
					situation.under65 = situation.under65 + 1
				end
			end
			local allyTarget = Fu.GetProperTarget(allyHero)
			if allyHero ~= bot and Fu.IsGoingOnSomeone(allyHero) then
				if
					Fu.IsValidHero(allyTarget)
					and not Fu.IsSuspiciousIllusion(allyTarget)
					and GetUnitToUnitDistance(allyHero, allyTarget) <= radius
				then
					situation.fighting = true
					if
						Fu.IsChasingTarget(allyHero, allyTarget)
						and not Fu.IsDisabled(allyTarget)
						and GetUnitToUnitDistance(allyHero, allyTarget) > allyHero:GetAttackRange() + 50
					then
						situation.chasing = true
					end
				end
			end
			if
				Fu.IsRetreating(allyHero)
				and allyHero:WasRecentlyDamagedByAnyHero(3.0)
				and #Fu.GetEnemiesNearLoc(allyHero:GetLocation(), 900) > 0
			then
				situation.escaping = true
			end
			if
				allyHero ~= bot
				and (Fu.IsDoingRoshan(allyHero) or Fu.IsDoingTormentor(allyHero))
				and (Fu.IsRoshan(allyTarget) or Fu.IsTormentor(allyTarget))
				and Fu.IsInRange(allyHero, allyTarget, 1200)
				and Fu.IsAttacking(allyHero)
			then
				situation.objective = true
			end
		end
	end
	return situation
end

-- Toggle the song on: a reason to sing and mana for a few beats (the songs cost 25/35/45, datafeed hero_id=155).
function X.ConsiderAmphibianRhapsody(now)
	if
		not Fu.CanCastAbility(amphibianRhapsodyAbility)
		or amphibianRhapsodyAbility:GetToggleState()
		or not LargoRules.ToggleOrderReady(now, rhapsody.toggleOrderAt, rhapsody.flipAt)
		or now < rhapsody.holdUntil
	then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local situation = X.RhapsodySituation(amphibianRhapsodyAbility:GetSpecialValueInt("radius"), false)
	local first, second, why = LargoRules.ChooseSongs(situation)
	if first == nil then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	rhapsody.lastSituation = situation
	if Fu.IsRealInvisible(bot) and not situation.fighting then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local song = songByKey[first]
	local songCost = math.max(song:GetManaCost(), 25)
	if not LargoRules.CanStartSong(bot:GetMana(), songCost, second and 2 or 1) then
		LogLargo("start-mana", 5, "rhapsody-skip why=mana song=%s mana=%d cost=%d", first, bot:GetMana(), songCost)
		return BOT_ACTION_DESIRE_NONE, nil
	end
	rhapsody.first, rhapsody.second, rhapsody.why = first, second, why
	return BOT_ACTION_DESIRE_HIGH, why
end

-- Every think, before any gate: notices the song starting and ending, the Groovin' stacks, and what the last
-- strum did. Returns whether the song is on.
function X.TrackRhapsody(now)
	local isOn = bot:HasModifier(RHAPSODY_MODIFIER)
	local stacks = Fu.GetModifierCount(bot, GROOVIN_MODIFIER)
	-- No think of ours reached Largo for a while (another order owned the item think).
	if isOn and rhapsody.on and rhapsody.lastThinkAt ~= nil and now - rhapsody.lastThinkAt > 0.5 then
		X.LogStrumSkip("no-think", string.format("gap=%.1f", now - rhapsody.lastThinkAt))
	end
	rhapsody.lastThinkAt = now
	if isOn and not rhapsody.on then
		rhapsody.on = true
		rhapsody.onAt = now
		rhapsody.flipAt = now
		rhapsody.anchor = now
		rhapsody.lastBeat = now
		rhapsody.lastReasonAt = now
		rhapsody.pending = nil
		rhapsody.strums, rhapsody.hits, rhapsody.reanchors, rhapsody.noCast = 0, 0, 0, 0
		rhapsody.missStreak = 0
		rhapsody.ableSince = nil
		-- Settles what the game files can't: are the basic abilities hidden during the song, are the songs
		-- unhidden, trained and castable.
		local song = songByKey[rhapsody.first] or fightSongAbility
		print(
			string.format(
				"[SHy-LARGO] t=%.0f largo rhapsody-on at=%.2f stacks=%d lickHidden=%s stompHidden=%s croakHidden=%s songHidden=%s songLevel=%d songCastable=%s songCost=%d toggle=%s cap=%d rhapsodyLevel=%d",
				now,
				now,
				stacks,
				Bool(catchyLickAbility:IsHidden()),
				Bool(frogstompAbility:IsHidden()),
				Bool(croakOfGeniusAbility:IsHidden()),
				Bool(song:IsHidden()),
				song:GetLevel(),
				Bool(song:IsFullyCastable()),
				song:GetManaCost(),
				Bool(amphibianRhapsodyAbility:GetToggleState()),
				X.GroovinCap(),
				amphibianRhapsodyAbility:GetLevel()
			)
		)
	elseif not isOn and rhapsody.on then
		rhapsody.on = false
		rhapsody.flipAt = now
		print(
			string.format(
				"[SHy-LARGO] t=%.0f largo rhapsody-off held=%.1f strums=%d hits=%d reanchors=%d stacks=%d",
				now,
				now - rhapsody.onAt,
				rhapsody.strums,
				rhapsody.hits,
				rhapsody.reanchors,
				stacks
			)
		)
	end
	if isOn then
		if rhapsody.pending ~= nil then
			X.CheckStrum(now, stacks)
		elseif stacks ~= rhapsody.stacks then
			-- A change with no strum of ours (a stack lost on a missed beat): when it happens shows where the beat is.
			LogLargo(
				"groovin",
				1,
				"groovin-change from=%d to=%d phase=%.2f frac=%.2f",
				rhapsody.stacks,
				stacks,
				(now - rhapsody.onAt) % 1,
				now % 1
			)
		end
	end
	rhapsody.stacks = stacks
	return isOn
end

-- What the strum in flight did: one [SHy-LARGO] strum line per strum, written once the result is known.
-- Game 071 18:00: in a retreat the strum orders were lost (cast=no) and the song was turned off. A song order is
-- held for a moment against our own mode Thinks (bot._castHoldUntil: OhaCastGuard skips every SafeCall-wrapped
-- Think, and the item think calls X.CastHoldTick instead of SkillsComplement), and pushed again while the beat's
-- window lasts. Valve's own retreat Think (mode_retreat_generic.lua has no Think) is not held: the re-push covers it.
local STRUM_HOLD = 0.12
function X.HoldForStrum(now)
	if bot._castHoldUntil == nil or bot._castHoldUntil < now or rhapsody.holdOwned then
		bot._castHoldUntil = now + STRUM_HOLD
		rhapsody.holdOwned = true
		return "push-hold"
	end
	return "push"
end
function X.ReleaseStrumHold()
	if rhapsody.holdOwned then
		bot._castHoldUntil = nil
		rhapsody.holdOwned = false
	end
end
function X.CastHoldTick()
	X.TrackRhapsody(DotaTime())
end
-- Largo runs from a fight: a lost order or a blocked beat then does not end the song (he needs the run and heal songs).
function X.IsEscaping()
	return Fu.IsRetreating(bot) or rhapsody.why ~= nil and string.find(rhapsody.why, "escape", 1, true) ~= nil
end

-- The Groovin' cap now: max_stacks of the ability (4/5/6 by level since 7.42a, LargoRules.MaxStacks).
function X.GroovinCap()
	return LargoRules.MaxStacks(
		amphibianRhapsodyAbility:GetSpecialValueInt("max_stacks"),
		amphibianRhapsodyAbility:GetLevel()
	)
end

function X.CheckStrum(now, stacks)
	local pending = rhapsody.pending
	local since = now - pending.at
	-- The strum went out: the songs' shared cooldown runs, or the mana is gone.
	local manaSpent = pending.mana - bot:GetMana()
	if not pending.cast and (pending.song:GetCooldownTimeRemaining() > 0 or manaSpent >= pending.cost * 0.6) then
		pending.cast = true
		pending.castAt = now
		pending.cdSeen = pending.song:GetCooldownTimeRemaining()
		X.ReleaseStrumHold()
	end
	-- Not out yet: the order was lost (a mode's move replaced it). Again, while the beat's window lasts.
	if
		not pending.cast
		and X.CanStrum()
		and now - pending.lastPushAt >= 0.06
		and LargoRules.ShouldRepush(now - pending.beat, pending.attempts)
		and X.SongBlockReason(pending.song) == nil
	then
		pending.attempts = pending.attempts + 1
		pending.lastPushAt = now
		bot:ActionPush_UseAbility(pending.song)
		X.HoldForStrum(now)
		return
	end
	if pending.cost2 ~= nil and manaSpent >= (pending.cost + pending.cost2) * 0.8 then
		pending.both = true
	end
	-- Scepter: a second song that did not go out with the first (the shared 0.2s cooldown) gets another try while
	-- the beat's grace lasts.
	if
		pending.second ~= nil
		and not pending.both
		and not pending.retried
		and pending.cast
		and X.CanStrum()
		and now - pending.beat <= LargoRules.GRACE * 0.9
		and X.SongBlockReason(pending.second) == nil
	then
		pending.retried = true
		bot:ActionPush_UseAbility(pending.second)
		return
	end
	local cap = X.GroovinCap()
	local result = LargoRules.StrumResult(pending.before, stacks, cap)
	if since < 0.15 or result == "miss" and since < 0.5 then
		return
	end
	rhapsody.strums = rhapsody.strums + 1
	if result == "hit" then
		rhapsody.hits = rhapsody.hits + 1
	end
	local castDelay = pending.cast and pending.castAt - pending.beat or -1
	-- Only a strum that went out on time says anything about the beat (a late or lost order does not, game 071).
	local castOnTime = pending.cast and castDelay <= LargoRules.GRACE
	if result == "miss" and castOnTime then
		rhapsody.missStreak = rhapsody.missStreak + 1
	elseif result ~= "miss" then
		rhapsody.missStreak = 0
	end
	if pending.cast then
		rhapsody.noCast = 0
	elseif X.CanStrum() and LargoRules.CountsAsNoCast(false, nil, X.IsEscaping()) then
		-- A strum lost to a stun or Winter's Curse that landed after the order is not the cast failing.
		rhapsody.noCast = rhapsody.noCast + 1
	end
	local reanchor = "no"
	if LargoRules.MayReanchor(rhapsody.reanchors, rhapsody.hits, rhapsody.missStreak) then
		local newAnchor = LargoRules.Reanchor(rhapsody.anchor, result, castOnTime, LargoRules.REANCHOR_SHIFT)
		if newAnchor ~= rhapsody.anchor then
			rhapsody.anchor = newAnchor
			rhapsody.reanchors = rhapsody.reanchors + 1
			rhapsody.missStreak = 0
			reanchor = "yes"
			if
				not LargoRules.MayReanchor(rhapsody.reanchors, rhapsody.hits, rhapsody.missStreak)
				and rhapsody.hits == 0
			then
				-- A whole beat swept with no hit: the stacks don't tell, keep the toggle-on beat from now on.
				rhapsody.anchor = rhapsody.onAt
				reanchor = "stop"
			end
		end
	end
	print(
		string.format(
			"[SHy-LARGO] t=%.0f largo strum song=%s second=%s why=%s before=%d after=%d hit=%s cast=%s via=%s attempts=%d castDelay=%.2f cdSeen=%.2f double=%s phase=%.2f frac=%.2f late=%.2f reanchor=%s n=%d hits=%d cap=%d",
			now,
			pending.key,
			tostring(pending.key2),
			rhapsody.why,
			pending.before,
			stacks,
			result,
			Bool(pending.cast),
			pending.via,
			pending.attempts,
			castDelay,
			pending.cdSeen or -1,
			pending.key2 == nil and "none" or pending.both and "both" or pending.retried and "retried" or "first-only",
			(pending.at - rhapsody.onAt) % 1,
			pending.at % 1,
			pending.at - pending.beat,
			reanchor,
			rhapsody.strums,
			rhapsody.hits,
			cap
		)
	)
	rhapsody.pending = nil
end

-- The Lick or Frogstomp to end the song for, or nil: "lick" | "stomp", its target, the spell's reason.
function X.SongBreakPlay(songHasReason)
	local stacks = Fu.GetModifierCount(bot, GROOVIN_MODIFIER)
	local alliesNear = 0
	for _, allyHero in pairs(nearbyAllies) do
		if
			allyHero ~= bot
			and Fu.IsValidHero(allyHero)
			and not allyHero:IsIllusion()
			and Fu.IsInRange(bot, allyHero, 900)
		then
			alliesNear = alliesNear + 1
		end
	end
	local lickDesire, lickTarget, lickWhy = X.ConsiderCatchLick(true)
	if lickDesire > 0 and LargoRules.BreakSongFor(lickWhy, stacks, 1, alliesNear, songHasReason) then
		return "lick", lickTarget, lickWhy
	end
	local stompDesire, _, stompWhy, stompCount, stompTarget = X.ConsiderFrogstomp(true)
	if stompDesire > 0 and LargoRules.BreakSongFor(stompWhy, stacks, stompCount, alliesNear, songHasReason) then
		return "stomp", stompTarget, stompWhy
	end
	return nil, nil, nil
end

-- While the song is on: pick the songs, end the song when there is nothing to sing for, strum on the beat.
-- Returns whether it gave an order.
function X.RhapsodyThink(now)
	local situation = X.RhapsodySituation(amphibianRhapsodyAbility:GetSpecialValueInt("radius"), true)
	local first, second, why = LargoRules.ChooseSongs(situation)
	if first ~= nil then
		rhapsody.lastReasonAt = now
		if first ~= rhapsody.first or second ~= rhapsody.second then
			LogLargo(
				"song",
				2,
				"song-change song=%s second=%s why=%s missing=%d lowest=%.2f healers=%d under65=%d enemies=%d mp=%.2f",
				first,
				tostring(second),
				why,
				situation.missing,
				situation.hurtHp,
				situation.healCount,
				situation.under65,
				situation.enemies,
				situation.mpRatio
			)
		end
		rhapsody.first, rhapsody.second, rhapsody.why = first, second, why
	end
	if rhapsody.ableSince == nil then
		rhapsody.ableSince = now
	end
	-- A Catchy Lick or Frogstomp worth more than the song (game 071, maintainer): end the song for it. The spells show
	-- again once the song is off and the normal rules cast them; the toggle-on rule starts the song again after.
	-- With no song worth playing now, any Lick or Frogstomp play beats a disarmed, idle song (game 071 23:10).
	local toggleReady = LargoRules.ToggleOrderReady(now, rhapsody.toggleOrderAt, rhapsody.flipAt)
	if Fu.CanCastAbility(amphibianRhapsodyAbility) and toggleReady then
		local play, playTarget, playWhy = X.SongBreakPlay(first ~= nil)
		if play ~= nil then
			rhapsody.toggleOrderAt = now
			rhapsody.lastOffWhy = play
			LogLargo(
				"toggle-off",
				1,
				"rhapsody-toggle off why=%s target=%s play=%s held=%.1f stacks=%d strums=%d hits=%d mana=%d",
				play,
				ShortName(playTarget),
				playWhy,
				now - rhapsody.onAt,
				Fu.GetModifierCount(bot, GROOVIN_MODIFIER),
				rhapsody.strums,
				rhapsody.hits,
				bot:GetMana()
			)
			bot:Action_UseAbility(amphibianRhapsodyAbility)
			return true
		end
	end
	local firstSong = songByKey[rhapsody.first] or fightSongAbility
	local offWhy = LargoRules.ToggleOffReason(
		now,
		rhapsody.lastReasonAt,
		bot:GetMana() >= firstSong:GetManaCost(),
		LargoRules.TOGGLE_OFF_AFTER,
		rhapsody.noCast,
		X.IsEscaping() and 0 or now - rhapsody.ableSince
	)
	if offWhy ~= nil and Fu.CanCastAbility(amphibianRhapsodyAbility) and toggleReady then
		rhapsody.toggleOrderAt = now
		if offWhy == "no-cast" then
			-- The songs don't go out: no new song for a while rather than a disarmed, silent Largo.
			rhapsody.holdUntil = now + LargoRules.NO_CAST_HOLD
		elseif offWhy == "idle" or offWhy == "silent" then
			-- A new top-up waits LargoRules.TOP_UP_REST after this (the on / idle-off loop, games 081 and 083).
			rhapsody.idleOffAt = now
		end
		rhapsody.lastOffWhy = offWhy
		-- last=: what the song was for when its reason ended; reasonFor=: seconds of the song that had a reason;
		-- lowest= / missing=: the group's HP now (an idle top-up should end with the group healed).
		LogLargo(
			"toggle-off",
			1,
			"rhapsody-toggle off why=%s last=%s held=%.1f reasonFor=%.1f strums=%d hits=%d mana=%d lowest=%.2f lowestHero=%s missing=%d mp=%.2f",
			offWhy,
			rhapsody.why,
			now - rhapsody.onAt,
			math.max(0, rhapsody.lastReasonAt - rhapsody.onAt),
			rhapsody.strums,
			rhapsody.hits,
			bot:GetMana(),
			situation.hurtHp,
			situation.hurtName,
			situation.missing,
			situation.mpRatio
		)
		bot:Action_UseAbility(amphibianRhapsodyAbility)
		return true
	end
	if rhapsody.pending ~= nil then
		return false
	end
	-- Every beat while the song is on (also in the seconds before it ends: the Groovin' stacks are armor and
	-- cheaper songs), with the songs chosen last.
	local beatTime = LargoRules.BeatDue(now, rhapsody.anchor, rhapsody.lastBeat, LargoRules.BEAT, LargoRules.LATE)
	if beatTime == nil then
		return false
	end
	-- Beats that went by with no think reaching here (game 071 23:10: 6s of song with no strum line at all).
	local missedBeats = math.floor((beatTime - rhapsody.lastBeat) / LargoRules.BEAT + 0.5) - 1
	if missedBeats >= 1 then
		X.LogStrumSkip("beat-gap", string.format("missed=%d", missedBeats))
	end
	rhapsody.lastBeat = beatTime
	local blocked = X.SongBlockReason(firstSong)
	if blocked ~= nil then
		if LargoRules.CountsAsNoCast(false, blocked, X.IsEscaping()) then
			rhapsody.noCast = rhapsody.noCast + 1
		end
		LogLargo(
			"strum-blocked",
			3,
			"strum-blocked why=%s song=%s hidden=%s level=%d castable=%s cd=%.2f mana=%d cost=%d",
			blocked,
			rhapsody.first,
			Bool(firstSong:IsHidden()),
			firstSong:GetLevel(),
			Bool(firstSong:IsFullyCastable()),
			firstSong:GetCooldownTimeRemaining(),
			bot:GetMana(),
			firstSong:GetManaCost()
		)
		return false
	end
	local secondSong = rhapsody.second and songByKey[rhapsody.second] or nil
	if
		secondSong ~= nil
		and X.SongBlockReason(secondSong, firstSong:GetManaCost() + secondSong:GetManaCost()) ~= nil
	then
		secondSong = nil
	end
	rhapsody.pending = {
		at = now,
		beat = beatTime,
		song = firstSong,
		key = rhapsody.first,
		key2 = secondSong and rhapsody.second or nil,
		second = secondSong,
		before = Fu.GetModifierCount(bot, GROOVIN_MODIFIER),
		mana = bot:GetMana(),
		cost = firstSong:GetManaCost(),
		cost2 = secondSong and secondSong:GetManaCost() or nil,
		cast = false,
		both = false,
		retried = false,
		attempts = 1,
		lastPushAt = now,
	}
	-- Push, not Action_: the instant song goes first and the walk or other order resumes after it.
	if secondSong ~= nil then
		bot:ActionPush_UseAbility(secondSong)
	end
	bot:ActionPush_UseAbility(firstSong)
	rhapsody.pending.via = X.HoldForStrum(now)
	rhapsody.ableSince = now
	return true
end
return X
