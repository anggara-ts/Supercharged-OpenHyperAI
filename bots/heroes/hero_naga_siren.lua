-- Naga Siren: skill build, item build, and ability use for this hero.
-- Accidental globals made file-local (#13): every bot shares one Lua state, so these were shared.
local botTarget
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 10, 0 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } }
local tAllAbilityBuildList = { { 1, 3, 2, 1, 1, 3, 1, 3, 3, 6, 6, 2, 2, 2, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 12,535 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_quelling_blade",
	"item_slippers",
	"item_wraith_band",
	"item_power_treads",
	"item_manta",
	"item_diffusal_blade",
	"item_heart",
	"item_bloodthorn",
	"item_butterfly",
	"item_disperser",
	"item_travel_boots",
	"item_aghanims_shard",
	"item_ultimate_scepter_2",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2 has 535 matches, built from pos 1 (12,535) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = sRoleItemsBuyList["pos_1"]
-- Stratz 7.42, week of 19 Nov 2026: pos 4, 1,004 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_diffusal_blade",
	"item_manta",
	"item_heart",
	"item_disperser",
	"item_bloodthorn",
	"item_skadi",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 5 has 982 matches, built from pos 4 (1,004) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = sRoleItemsBuyList["pos_4"]
-- Stratz 7.42a, week of 10 Dec 2026: pos 3 has 897 matches, built from pos 1 (12,535) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = sRoleItemsBuyList["pos_1"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_PL" }, { "item_manta", "item_quelling_blade" }
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(minion)
	if Minion.IsValidUnit(minion) then
		if minion:IsIllusion() then
			minion.isIllusion = true
		end
		Minion.IllusionThink(minion)
	end
end
local mirrorImageAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "naga_siren")
local ensnareAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[2]), "sAbilityList[2]", "naga_siren")
local riptideAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[3]), "sAbilityList[3]", "naga_siren")
local songOfTheSirenAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "naga_siren")
local songCancelAbility = SafeAbility(
	bot:GetAbilityByName("naga_siren_song_of_the_siren_cancel"),
	"naga_siren_song_of_the_siren_cancel",
	"naga_siren"
)
local reelInAbility = SafeAbility(bot:GetAbilityByName("naga_siren_reel_in"), "naga_siren_reel_in", "naga_siren")
local mirrorImageDesire, mirrorImageTarget
local ensnareDesire, ensnareTarget
local riptideDesire, riptideTarget
local songDesire, songTarget
local songCancelDesire, songCancelTarget
local reelInDesire
local aetherRange = 0
local NagaSongRules = require(GetScriptDirectory() .. "/lib/systems/naga_song_rules")
-- #589: our team's recent ultimates, big area spells and blinks (human or bot), for the save Song's skip rule.
-- { at, kind, spell, by, x, y }, kept for NagaSongRules' windows (2-3 s).
local allyCasts = {}
do
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		EnemySpells.AddCastListener(function(cast)
			if type(cast) ~= "table" or cast.team ~= GetTeam() then
				return
			end
			local heroName = cast.heroName
			if
				type(heroName) ~= "string"
				or string.find(heroName, "^npc_dota_hero_") == nil
				or heroName == "npc_dota_hero_naga_siren"
			then
				return
			end
			local isUltimate = false
			if cast.ability ~= nil and type(cast.ability) ~= "string" then
				local okUlt, ult = pcall(function()
					return cast.ability:IsUltimate()
				end)
				isUltimate = okUlt and ult == true
			end
			local kind = NagaSongRules.Kind(cast.spell, isUltimate)
			if kind == nil then
				return
			end
			-- The blink's landing or the spell's target point; a no-target spell (Echo Slam): the caster's spot.
			local point, from = nil, "reported"
			if NagaSongRules.Placed(cast.location) then
				point = cast.location
			elseif cast.caster ~= nil then
				local okLoc, loc = pcall(function()
					return cast.caster:GetLocation()
				end)
				point, from = okLoc and NagaSongRules.Placed(loc) and loc or nil, "caster"
			end
			if point == nil then
				return
			end
			local now = DotaTime()
			local by = (string.gsub(heroName, "npc_dota_hero_", ""))
			allyCasts = NagaSongRules.Prune(allyCasts, now)
			allyCasts[#allyCasts + 1] = { at = now, kind = kind, spell = cast.spell, by = by, x = point.x, y = point.y }
			-- Proves the recording half (the human's casts reach the listener, IsUltimate reads) even in a game where
			-- no save Song is skipped. Once per 3 s.
			if now >= (bot._nagaAllyCastLogAt or -999) then
				bot._nagaAllyCastLogAt = now + 3
				pcall(
					print,
					string.format(
						"[SHy-NAGA] t=%.0f naga_siren ally-cast by=%s spell=%s kind=%s loc=%s",
						now,
						by,
						tostring(cast.spell),
						kind,
						from
					)
				)
			end
		end)
	end
end
local mpRatio, nearbyEnemies
function X.SkillsComplement()
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	local context = AbilityContext.Build(bot)
	aetherRange = context.aetherRange
	mpRatio = context.mp
	botTarget = context.target
	nearbyEnemies = context.enemies
	mirrorImageDesire = X.ConsiderQ()
	ensnareDesire, ensnareTarget = X.ConsiderW()
	local songTarget, songReason
	songDesire, songTarget, songReason = X.ConsiderR()
	songCancelDesire = X.ConsiderSR()
	if mirrorImageDesire > 0 then
		bot:Action_ClearActions(false)
		bot:Action_UseAbility(mirrorImageAbility)
		return
	end
	if ensnareDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(ensnareAbility, ensnareTarget)
		return
	end
	reelInDesire = X.ConsiderReelIn()
	if reelInDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:Action_UseAbility(reelInAbility)
		return
	end
	if songDesire > 0 then
		-- Why she sang, for the early end (X.ConsiderSR): the saved ally is followed until the save is done.
		local why = songReason == "R-save" and "save"
			or (type(songReason) == "string" and string.find(songReason, "^R%-撤退") and "escape")
			or "ambush"
		bot._nagaSong = { at = DotaTime(), reason = why, ally = why == "save" and songTarget or nil }
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbility(songOfTheSirenAbility)
		return
	end
	if songCancelDesire > 0 then
		bot:Action_UseAbility(songCancelAbility)
		return
	end
end
function X.ConsiderQ()
	if not mirrorImageAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = mirrorImageAbility:GetLevel()
	local castPoint = mirrorImageAbility:GetCastPoint()
	local manaCost = mirrorImageAbility:GetManaCost()
	local damage = mirrorImageAbility:GetAbilityDamage()
	local damageType = DAMAGE_TYPE_MAGICAL
	local closeEnemies = Fu.GetAroundEnemyHeroList(800)
	local enemiesInFightRange = Fu.GetAroundEnemyHeroList(1200)
	local castTarget = nil
	local castReason = nil
	if Fu.IsInTeamFight(bot, 1000) then
		if #enemiesInFightRange >= 2 then
			castTarget = enemiesInFightRange[1]
			castReason = "Q-团战" .. Fu.Chat.GetNormName(castTarget)
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, 700) then
			castTarget = botTarget
			castReason = "Q-攻击:" .. Fu.Chat.GetNormName(castTarget)
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
	end
	if Fu.IsLaning(bot) then
		local attackTarget = bot:GetAttackTarget()
		if Fu.IsValidHero(attackTarget) and Fu.IsInRange(bot, attackTarget, 600) then
			castTarget = attackTarget
			castReason = "Q-对线"
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
		if bot:WasRecentlyDamagedByAnyHero(1.0) and #closeEnemies >= 1 and mpRatio > 0.4 then
			castTarget = bot
			castReason = "Q-对线防御伤害"
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
	end
	if Fu.IsFarming(bot) then
		local attackTarget = bot:GetAttackTarget()
		if
			Fu.IsValid(attackTarget)
			and not attackTarget:HasModifier("modifier_fountain_glyph")
			and Fu.IsInRange(bot, attackTarget, 500)
		then
			return BOT_ACTION_DESIRE_HIGH, attackTarget, "Q-打钱"
		end
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot) then
		local laneCreeps = bot:GetNearbyLaneCreeps(800, true)
		local nearbyTowers = bot:GetNearbyTowers(800, true)
		local nearbyBarracks = bot:GetNearbyBarracks(800, true)
		if #laneCreeps >= 1 or #nearbyTowers >= 1 or #nearbyBarracks >= 1 then
			if botTarget ~= nil then
				castTarget = botTarget
				castReason = "Q-推线推塔"
				return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
			end
		end
		local attackTarget = bot:GetAttackTarget()
		if Fu.IsValidBuilding(attackTarget) and attackTarget:GetTeam() ~= bot:GetTeam() then
			castTarget = attackTarget
			castReason = "Q-拆建筑"
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
	end
	if Fu.IsRetreating(bot) and #closeEnemies >= 1 then
		for _, enemyHero in pairs(closeEnemies) do
			if Fu.IsValid(enemyHero) and Fu.CanCastOnMagicImmune(enemyHero) then
				castTarget = enemyHero
				castReason = "Q-撤退时掩护" .. Fu.Chat.GetNormName(castTarget)
				return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
			end
		end
	end
	if abilityLevel >= 4 and Fu.IsAllowedToSpam(bot, 80) then
		local nearbyCreeps = bot:GetNearbyCreeps(1600, true)
		local nearbyTowers = bot:GetNearbyTowers(1600, true)
		if #nearbyCreeps >= 1 or #nearbyTowers >= 1 or #nearbyEnemies >= 1 then
			castTarget = bot
			castReason = "Q-通用的情况"
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(botTarget, bot, 800)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsAttacking(bot)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(botTarget, bot, 800) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderW()
	if not ensnareAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = ensnareAbility:GetLevel()
	local castRange = ensnareAbility:GetCastRange() + aetherRange
	local castPoint = ensnareAbility:GetCastPoint()
	local manaCost = ensnareAbility:GetManaCost()
	local damage = ensnareAbility:GetAbilityDamage()
	local damageType = DAMAGE_TYPE_MAGICAL
	local nearbyEnemies = Fu.GetAroundEnemyHeroList(castRange)
	local enemiesInExtendedRange = Fu.GetAroundEnemyHeroList(castRange + 200)
	local castTarget = nil
	local castReason = nil
	for _, enemyHero in pairs(enemiesInExtendedRange) do
		if
			Fu.IsValid(enemyHero)
			and (Fu.CanCastOnNonMagicImmune(enemyHero) or Fu.CanCastOnMagicImmune(enemyHero) and bot:HasScepter())
			-- Any channel, not only a TP: Ensnare "interrupts the target" (datafeed), so a channeled
			-- ultimate is stopped too.
			and enemyHero:IsChanneling()
		then
			if DotaTime() >= (bot._nagaNetLogAt or -999) then
				bot._nagaNetLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-NAGA] t=%.0f ensnare-interrupt target=%s tp=%s",
						DotaTime(),
						(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", "")),
						tostring(enemyHero:HasModifier("modifier_teleporting"))
					)
				)
			end
			castTarget = enemyHero
			castReason = "W-打断TP:" .. Fu.Chat.GetNormName(enemyHero)
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange)
			and (Fu.CanCastOnNonMagicImmune(botTarget) or Fu.CanCastOnMagicImmune(botTarget) and bot:HasScepter())
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and not Fu.IsDisabled(botTarget)
			and Fu.IsRunning(botTarget)
			and bot:IsFacingLocation(botTarget:GetLocation(), 20)
			and not botTarget:IsFacingLocation(bot:GetLocation(), 140)
		then
			castTarget = botTarget
			castReason = "W-攻击" .. Fu.Chat.GetNormName(castTarget)
			return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
		end
		for _, enemyHero in pairs(nearbyEnemies) do
			if Fu.IsValid(enemyHero) then
				if
					enemyHero:HasModifier("modifier_item_glimmer_cape")
					or enemyHero:HasModifier("modifier_invisible")
					or enemyHero:HasModifier("modifier_item_shadow_amulet_fade")
				then
					if
						(
							Fu.CanCastOnNonMagicImmune(enemyHero)
							or Fu.CanCastOnMagicImmune(enemyHero) and bot:HasScepter()
						)
						and Fu.CanCastOnTargetAdvanced(enemyHero)
						and not enemyHero:HasModifier("modifier_item_dustofappearance")
						and not enemyHero:HasModifier("modifier_slardar_amplify_damage")
						and not enemyHero:HasModifier("modifier_bloodseeker_thirst_vision")
						and not enemyHero:HasModifier("modifier_sniper_assassinate")
						and not enemyHero:HasModifier("modifier_bounty_hunter_track")
					then
						castTarget = enemyHero
						castReason = "W-显隐" .. Fu.Chat.GetNormName(castTarget)
						return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
					end
				end
			end
		end
	end
	if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(5.0) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValid(enemyHero)
				and (Fu.CanCastOnNonMagicImmune(enemyHero) or Fu.CanCastOnMagicImmune(enemyHero) and bot:HasScepter())
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not enemyHero:IsDisarmed()
				and enemyHero:IsFacingLocation(bot:GetLocation(), 30)
			then
				castTarget = enemyHero
				castReason = "W-撤退" .. Fu.Chat.GetNormName(castTarget)
				return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderR()
	if not songOfTheSirenAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = songOfTheSirenAbility:GetLevel()
	local radius = songOfTheSirenAbility:GetSpecialValueInt("radius")
	local castPoint = songOfTheSirenAbility:GetCastPoint()
	local manaCost = songOfTheSirenAbility:GetManaCost()
	local damage = 0
	local damageType = DAMAGE_TYPE_MAGICAL
	local nearbyEnemies = Fu.GetAroundEnemyHeroList(radius - 200)
	local castTarget = nil
	local castReason = nil
	-- Team save: in a fight, 2+ enemy heroes inside the Song radius and an allied hero (Naga too) under
	-- 30% HP who was just hit. Song puts every enemy in range in a stasis where they cannot act or be
	-- attacked (datafeed); it was only cast to ambush or to escape alone.
	-- #589 (game 256): not for 3 s after an allied hero's ultimate or big area spell, nor 2 s after its blink, lands
	-- within the Song radius of those enemies (NagaSongRules.SkipFor): the sleep would shield them from our follow-up,
	-- or waste the spell still to come (4 of 6 Songs came within 3 s of the human Earthshaker's Echo Slam).
	if Fu.IsInTeamFight(bot, 1200) then
		local foes = 0
		local held = 0
		local foePoints = {}
		for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, radius - 50, true, BOT_MODE_NONE) or {}) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
			then
				foes = foes + 1
				-- Held by our team (stun, hex, nightmare; a Black Hole or Chronosphere is a stun). Not a root.
				if enemyHero:IsStunned() or enemyHero:IsHexed() or enemyHero:IsNightmared() then
					held = held + 1
				end
				local at = enemyHero:GetLocation()
				foePoints[#foePoints + 1] = { x = at.x, y = at.y }
			end
		end
		if foes >= 2 and NagaSongRules.FoesHeld(foes, held) then
			-- Our team already holds them: a Song would free them (NagaSongRules.FoesHeld). The ambush and
			-- escape Songs below still run.
			if DotaTime() >= (bot._nagaSongSkipLogAt or -999) then
				bot._nagaSongSkipLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-NAGA] t=%.0f naga_siren song-skip why=foes-held held=%d foes=%d",
						DotaTime(),
						held,
						foes
					)
				)
			end
		elseif foes >= 2 then
			for _, ally in pairs(Fu.GetNearbyHeroes(bot, radius - 50, false, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(ally)
					and not ally:IsIllusion()
					and Fu.GetHP(ally) < 0.3
					and ally:WasRecentlyDamagedByAnyHero(2.0)
				then
					local allyName = (string.gsub(ally:GetUnitName(), "npc_dota_hero_", ""))
					local skipCast, skipAgo =
						NagaSongRules.SkipFor(allyCasts, DotaTime(), foePoints, radius - 50, allyName)
					if skipCast ~= nil then
						if DotaTime() >= (bot._nagaSongSkipLogAt or -999) then
							bot._nagaSongSkipLogAt = DotaTime() + 3
							pcall(
								print,
								string.format(
									"[SHy-NAGA] t=%.0f naga_siren song-skip why=%s by=%s spell=%s ago=%.1f ally=%s hp=%.2f foes=%d",
									DotaTime(),
									skipCast.kind == "blink" and "ally-blink" or "ally-ult",
									tostring(skipCast.by),
									tostring(skipCast.spell),
									skipAgo,
									allyName,
									Fu.GetHP(ally),
									foes
								)
							)
						end
						-- No save Song for this ally now: the next low ally is checked, and the ambush and escape
						-- Songs below still run.
					else
						if DotaTime() >= (bot._nagaSongLogAt or -999) then
							bot._nagaSongLogAt = DotaTime() + 3
							pcall(
								print,
								string.format(
									"[SHy-NAGA] t=%.0f song-save ally=%s hp=%.2f foes=%d",
									DotaTime(),
									allyName,
									Fu.GetHP(ally),
									foes
								)
							)
						end
						return BOT_ACTION_DESIRE_HIGH, ally, "R-save"
					end
				end
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		-- The target must be inside the Song radius (900/1150/1400, game data): it took 800-1400 at
		-- every level, so at level 1-2 the target could stand outside the Song it was cast for.
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, math.min(1400, radius - 50))
			and not Fu.IsInRange(bot, botTarget, 800)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not botTarget:WasRecentlyDamagedByAnyHero(3.0)
			and bot:IsFacingLocation(botTarget:GetLocation(), 20)
		then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 700, true, BOT_MODE_NONE)
			if #alliesNearTarget == 0 then
				castTarget = botTarget
				castReason = "R-伏击:" .. Fu.Chat.GetNormName(castTarget)
				return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
			end
		end
	end
	if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(3.0) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValid(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not enemyHero:IsDisarmed()
			then
				castTarget = enemyHero
				castReason = "R-撤退" .. Fu.Chat.GetNormName(castTarget)
				return BOT_ACTION_DESIRE_HIGH, castTarget, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderSR()
	if songCancelAbility:IsHidden() or not songCancelAbility:IsTrained() or not songCancelAbility:IsFullyCastable() then
		return 0
	end
	local song = bot._nagaSong
	if song ~= nil and DotaTime() - song.at <= 8 then
		local now = DotaTime()
		local radius = songOfTheSirenAbility:GetSpecialValueInt("radius")
		-- The enemy heroes in the Song. The sleeping ones are invulnerable, so Fu.GetNearbyHeroes / Fu.IsValidHero drop
		-- them (game 272 and seven other save Songs: sleepers=0 two seconds in, then save-away on no distance). The
		-- engine list is read here instead: a hero counts when it sleeps (NagaSongRules.SLEEP_MODIFIER) or is a valid
		-- hero (awake inside the radius). asleep= in the song-end line counts the sleeping ones.
		local sleepers, asleep = {}, 0
		for _, enemyHero in pairs(bot:GetNearbyHeroes(radius, true, BOT_MODE_NONE) or {}) do
			if
				enemyHero ~= nil
				and not enemyHero:IsNull()
				and enemyHero:IsAlive()
				and enemyHero:CanBeSeen()
				and enemyHero:IsHero()
				and not Fu.IsSuspiciousIllusion(enemyHero)
			then
				local sleeping = enemyHero:HasModifier(NagaSongRules.SLEEP_MODIFIER)
				if sleeping or Fu.IsValidHero(enemyHero) then
					if sleeping then
						asleep = asleep + 1
					end
					local at = enemyHero:GetLocation()
					sleepers[#sleepers + 1] = { x = at.x, y = at.y, unit = enemyHero }
				end
			end
		end
		-- Allied ultimates and blinks seen after the Song began (the same casts as the skip rule).
		local later = {}
		for _, cast in ipairs(allyCasts) do
			if cast.at > song.at then
				later[#later + 1] = cast
			end
		end
		local ally = song.ally
		local allyName = ally ~= nil and Fu.IsValid(ally) and (string.gsub(ally:GetUnitName(), "npc_dota_hero_", ""))
			or nil
		-- The saved ally's own blink away is his escape, not a spell on the sleepers.
		local allyCast = #sleepers > 0 and NagaSongRules.SkipFor(later, now, sleepers, radius, allyName) or nil
		local allyHp, allyFoeDist = nil, nil
		if ally ~= nil and Fu.IsValidHero(ally) then
			allyHp = Fu.GetHP(ally)
			-- nil when no enemy is seen (it was 99999, which ended every such save Song as save-away).
			local allyAt = ally:GetLocation()
			allyFoeDist = NagaSongRules.NearestFoeDist(allyAt.x, allyAt.y, sleepers)
		end
		local why =
			NagaSongRules.EndWhy(song, { now = now, allyHp = allyHp, allyFoeDist = allyFoeDist, allyCast = allyCast })
		if why ~= nil then
			bot._nagaSong = nil
			pcall(
				print,
				string.format(
					"[SHy-NAGA] t=%.0f naga_siren song-end why=%s song=%s secs=%.1f by=%s ally=%s hp=%s foeDist=%s sleepers=%d asleep=%d",
					now,
					why,
					song.reason,
					now - song.at,
					allyCast ~= nil and tostring(allyCast.by) or "-",
					allyName or "-",
					allyHp ~= nil and string.format("%.2f", allyHp) or "-",
					allyFoeDist ~= nil and string.format("%.0f", allyFoeDist) or "-",
					#sleepers,
					asleep
				)
			)
			return BOT_ACTION_DESIRE_HIGH, nil, "SR-" .. why
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, 300) then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 300, true, BOT_MODE_NONE)
			if alliesNearTarget ~= nil and #alliesNearTarget >= 3 then
				return BOT_ACTION_DESIRE_HIGH, botTarget, "SR-停止大招"
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderReelIn()
	if not bot:HasScepter() or not reelInAbility:IsFullyCastable() or Fu.IsInTeamFight(bot, 1400) then
		return BOT_ACTION_DESIRE_NONE
	end
	local searchRange = 1400
	local nearbyAllies = Fu.GetNearbyHeroes(bot, searchRange, false, BOT_MODE_NONE)
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, searchRange, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, searchRange)
			and not Fu.IsInRange(bot, enemyHero, bot:GetAttackRange() * 2)
			and enemyHero:HasModifier("modifier_naga_siren_ensnare")
			and #nearbyAllies >= #nearbyEnemies
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, searchRange)
			and not Fu.IsInRange(bot, botTarget, bot:GetAttackRange() * 2)
			and bot:IsFacingLocation(botTarget:GetLocation(), 30)
			and botTarget:HasModifier("modifier_naga_siren_ensnare")
			and #nearbyAllies >= #nearbyEnemies
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
return X
