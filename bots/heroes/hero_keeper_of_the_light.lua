-- Keeper Of The Light: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local CastRules = require(GetScriptDirectory() .. "/lib/systems/hero_cast_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = {
	{ ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } },
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } },
}
local tAllAbilityBuildList =
	{ { 1, 3, 1, 3, 1, 6, 1, 3, 3, 2, 6, 2, 2, 2, 6 }, { 1, 3, 1, 3, 1, 6, 1, 3, 3, 2, 6, 2, 2, 2, 6 } }
local nAbilityBuildList = tAllAbilityBuildList[1]
if sRole == "pos_2" then
	nAbilityBuildList = tAllAbilityBuildList[1]
end
if sRole == "pos_4" then
	nAbilityBuildList = tAllAbilityBuildList[2]
end
if sRole == "pos_5" then
	nAbilityBuildList = tAllAbilityBuildList[2]
end
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
if sRole == "pos_2" then
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
end
if sRole == "pos_4" then
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end
if sRole == "pos_5" then
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 17,000 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_boots",
	"item_dagon",
	"item_dagon_3",
	"item_travel_boots",
	"item_dagon_5",
	"item_octarine_core",
	"item_ultimate_scepter",
	"item_aghanims_shard",
	"item_sheepstick",
	"item_ultimate_scepter_2",
	"item_orchid",
	"item_wind_waker",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 1,214 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_faerie_fire",
	"item_boots",
	"item_travel_boots",
	"item_ultimate_scepter",
	"item_soul_booster",
	"item_aghanims_shard",
	"item_octarine_core",
	"item_sheepstick",
	"item_ultimate_scepter_2",
	"item_glimmer_cape",
	"item_cyclone",
	"item_ethereal_blade",
	"item_wind_waker",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1 has 429 matches, built from pos 2 (17,000) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = sRoleItemsBuyList["pos_2"]
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 8,670 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_wind_lace",
	"item_circlet",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_spirit_vessel",
	"item_force_staff",
	"item_ultimate_scepter",
	"item_aghanims_shard",
	"item_sheepstick",
	"item_ultimate_scepter_2",
	"item_dagon_5",
	"item_octarine_core",
	"item_moon_shard",
}
-- Pos 5 (#9, game 039): no Solar Crest rush. Stratz 7.41f (week of 5-11 Nov 2026, all ranks), pos 5, 8,183
-- matches: Solar Crest 4.3%, Mekansm 3.1% (its Guardian Greaves 1.5%); Aghanim's Scepter 79%, Magic Wand 52%,
-- Urn of Shadows 47%, Force Staff 40%, Spirit Vessel 37%, Glimmer Cape 35%. Order by when they are bought:
-- Wand and Urn by minute 10, Vessel ~17, Force Staff and Glimmer ~24, Scepter ~29. Pos 4 (12,985 matches)
-- reads the same: Scepter 81%, Urn 55%, Wand 54%, Vessel 41%, Force Staff 41%; Kaya and Sange 0.5%.
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 5,885 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_wind_lace",
	"item_circlet",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_force_staff",
	"item_glimmer_cape",
	"item_ultimate_scepter",
	"item_aghanims_shard",
	"item_ultimate_scepter_2",
	"item_spirit_vessel",
	"item_cyclone",
	"item_dagon_5",
	"item_moon_shard",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_ethereal_blade", "item_magic_wand" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_mid" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(minion)
	if Minion.IsValidUnit(minion) then
		Minion.IllusionThink(minion)
	end
end
local illuminateAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_illuminate"),
	"keeper_of_the_light_illuminate",
	"keeper_of_the_light"
)
local illuminateEndAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_illuminate_end"),
	"keeper_of_the_light_illuminate_end",
	"keeper_of_the_light"
)
local blindingLightAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_blinding_light"),
	"keeper_of_the_light_blinding_light",
	"keeper_of_the_light"
)
local chakraMagicAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_chakra_magic"),
	"keeper_of_the_light_chakra_magic",
	"keeper_of_the_light"
)
local solarBindAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_radiant_bind"),
	"keeper_of_the_light_radiant_bind",
	"keeper_of_the_light"
)
local willOWispAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_will_o_wisp"),
	"keeper_of_the_light_will_o_wisp",
	"keeper_of_the_light"
)
local spiritFormAbility = SafeAbility(
	bot:GetAbilityByName("keeper_of_the_light_spirit_form"),
	"keeper_of_the_light_spirit_form",
	"keeper_of_the_light"
)
local illuminateDesire, illuminateLocation
local illuminateEndDesire
local blindingLightDesire, blindingLightLocation
local chakraMagicDesire, chakraMagicTarget
local solarBindDesire, solarBindTarget
local willOWispDesire, willOWispLocation
local spiritFormDesire
local illuminateCastTime = -100
local nearbyAllies, nearbyEnemies
local botTarget
local isGoingOnSomeone
local isAttacking
-- [SHy-KOTL] one line per new behaviour, at most once per 3s (or period) per kind. key names the kind when the
-- line carries changing values (counts, names), so those values do not defeat the throttle.
function X.LogKotl(what, key, period)
	key = key or what
	bot._kotlLogAt = bot._kotlLogAt or {}
	if DotaTime() < (bot._kotlLogAt[key] or -999) then
		return
	end
	bot._kotlLogAt[key] = DotaTime() + (period or 3)
	pcall(print, string.format("[SHy-KOTL] t=%.0f keeper_of_the_light %s", DotaTime(), what))
end

-- Runs one #378 evidence function: an error prints (at most every 30s) instead of vanishing in a pcall.
function X.Evidence(fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		X.LogKotl("log-error err=" .. tostring(err), "log-error", 30)
	end
end

-- #378 evidence: how many enemy heroes Illuminate and Blinding Light reach, at the cast, at the release and when
-- nothing is cast. Log only: nothing below feeds a cast decision.
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
local IlluminateRules = require(GetScriptDirectory() .. "/lib/systems/illuminate_rules")
local LastWillRules = require(GetScriptDirectory() .. "/lib/systems/last_will_rules")
local HeroRoles = require(GetScriptDirectory() .. "/lib/data/hero_roles_map")
-- The wave geometry lives in bots/lib/systems/illuminate_rules.lua (pure, tested there and here).
-- Distance from (px, py) to the segment a-b (x / y only).
X.SegmentDistance = IlluminateRules.SegmentDistance
-- Points ({x, y}) a wave from origin toward aim passes over: length long, radius wide. Illuminate's wave goes
-- "range" (1550) at "radius" (400) from where Keeper channels (datafeed hero 90, 7.42). An aim on the origin itself
-- has no direction: count what stands within radius of the origin.
X.CountInWave = IlluminateRules.CountInWave
-- Where to aim or centre a spell: each point, and the middle of each pair of points (at most 5 heroes: 15).
X.AimCandidates = IlluminateRules.AimCandidates
-- Where a fight Blinding Light goes (IlluminateRules.FightBlindChoice; tests/test_keeper_of_the_light.lua).
X.FightBlindChoice = IlluminateRules.FightBlindChoice
-- The most points one wave can pass over, aimed at each candidate (X.AimCandidates) within length of the origin.
function X.BestWaveCount(points, origin, length, radius)
	local best = 0
	for _, aim in ipairs(X.AimCandidates(points)) do
		local dx, dy = aim.x - origin.x, aim.y - origin.y
		if dx * dx + dy * dy <= length * length then
			best = math.max(best, X.CountInWave(points, origin, aim, length, radius))
		end
	end
	return best
end
-- Points within radius of centre.
function X.CountInCircle(points, centre, radius)
	local count = 0
	for _, p in ipairs(points) do
		local dx, dy = p.x - centre.x, p.y - centre.y
		if dx * dx + dy * dy <= radius * radius then
			count = count + 1
		end
	end
	return count
end
-- The most points one circle of radius covers, centred on each candidate (X.AimCandidates) within castRange +
-- radius (a centre past the cast range moves in to castRange, toward the origin).
function X.BestCircleCount(points, origin, castRange, radius)
	local best = 0
	for _, candidate in ipairs(X.AimCandidates(points)) do
		local dx, dy = candidate.x - origin.x, candidate.y - origin.y
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist <= castRange + radius then
			local centre = candidate
			if dist > castRange then
				centre = { x = origin.x + dx / dist * castRange, y = origin.y + dy / dist * castRange }
			end
			best = math.max(best, X.CountInCircle(points, centre, radius))
		end
	end
	return best
end
-- Locations of the visible real enemy heroes (no illusions).
function X.EnemyHeroPoints()
	local points = {}
	for _, enemyHero in pairs(Fu.GetRealEnemyHeroes()) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() then
			points[#points + 1] = enemyHero:GetLocation()
		end
	end
	return points
end
function X.EnemyCreepPoints()
	local points = {}
	for _, creep in pairs(bot:GetNearbyCreeps(1600, true)) do
		if Fu.IsValid(creep) then
			points[#points + 1] = creep:GetLocation()
		end
	end
	return points
end
function X.ShortName(unit)
	if not Fu.IsValid(unit) then
		return "none"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
function X.ModeName()
	return RoamStats.ModeName(bot:GetActiveMode())
end
-- Illuminate cast (#378): `illuminate why=` plus the heroes and creeps in the wave's path, the mode and the target.
-- Also remembers the wave (origin, aim) for the release line; an order that has not started yet is replaced.
function X.LogIlluminateCast(why, location)
	local now = DotaTime()
	local origin = bot:GetLocation()
	local spirit = bot:HasModifier("modifier_keeper_of_the_light_spirit_form")
	X.MarkOrder("illuminate")
	if bot._kotlIllum == nil or bot._kotlIllum.castAt == nil then
		bot._kotlIllum = { orderAt = now, seenAt = now, origin = origin, aim = location, why = why, spirit = spirit }
	end
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local target = botTarget
	if bot.illuminate_status ~= nil then
		target = bot.illuminate_status[2]
	end
	X.LogKotl(
		string.format(
			"illuminate why=%s heroesPath=%d creepsPath=%d mode=%s target=%s spirit=%s waveDist=%.0f",
			tostring(why),
			X.CountInWave(X.EnemyHeroPoints(), origin, location, length, radius),
			X.CountInWave(X.EnemyCreepPoints(), origin, location, length, radius),
			X.ModeName(),
			X.ShortName(target),
			spirit and "yes" or "no",
			GetUnitToLocationDistance(bot, location)
		),
		"illuminate"
	)
end
-- Illuminate release (#378): when the wave goes, how long it charged and the enemy heroes in its path then.
-- Keeper channels it himself; in Spirit Form a separate spirit channels it (datafeed hero 90, Spirit Form), so
-- there the end shows as Illuminate End no longer castable, or max_channel_time after the cast. how= says which
-- signal fired. SkillsComplement does not run on every think, so a gap over 3s (death) drops the wave unlogged.
function X.TrackIlluminate()
	local state = bot._kotlIllum
	if state == nil or illuminateAbility == nil or illuminateAbility:IsNull() then
		return
	end
	local now = DotaTime()
	if now - state.seenAt > 3 then
		bot._kotlIllum = nil
		return
	end
	state.seenAt = now
	local activeAbility = bot:GetCurrentActiveAbility()
	local channeling = bot:IsChanneling()
		and activeAbility ~= nil
		and not activeAbility:IsNull()
		and activeAbility:GetName() == "keeper_of_the_light_illuminate"
	local endReady = illuminateEndAbility ~= nil
		and not illuminateEndAbility:IsNull()
		and not illuminateEndAbility:IsHidden()
		and illuminateEndAbility:IsFullyCastable()
	if state.castAt == nil then
		-- Started: on cooldown, channelling it, or Illuminate End offered. An order that never started is dropped.
		if channeling or endReady or illuminateAbility:GetCooldownTimeRemaining() > 0 then
			state.castAt = now
		elseif now - state.orderAt > 2 then
			bot._kotlIllum = nil
			return
		else
			return
		end
	end
	state.channelSeen = state.channelSeen or channeling
	state.endSeen = state.endSeen or endReady
	local maxChannel = illuminateAbility:GetSpecialValueFloat("max_channel_time")
	local how = nil
	if not bot:IsAlive() then
		how = "dead"
	elseif state.channelSeen and not channeling then
		how = "channel-end"
	elseif not state.channelSeen and state.endSeen and not endReady then
		how = "end-ability"
	elseif now - state.castAt >= maxChannel + 0.5 then
		how = "timer"
	end
	if how == nil then
		return
	end
	bot._kotlIllum = nil
	bot._kotlHoldWantAt = nil
	local secs = math.min(now - state.castAt, maxChannel)
	-- #378: what cut the channel. An order ended it before the full charge with no release of ours: the mode then,
	-- the action Keeper is on (GetCurrentActionType, a BOT_ACTION_TYPE_* number), whether the cast went out under
	-- the outpost hold, and whether he is disabled.
	if how == "channel-end" and not state.early and secs < maxChannel - 0.3 then
		X.LogKotl(
			string.format(
				"illuminate-cut secs=%.1f castWhy=%s castMode=%s mode=%s action=%s held=%s disabled=%s",
				secs,
				tostring(state.why),
				tostring(state.castMode),
				X.ModeName(),
				tostring(bot:GetCurrentActionType()),
				state.held and "yes" or "no",
				(bot:IsStunned() or bot:IsSilenced() or bot:IsHexed()) and "yes" or "no"
			),
			"illuminate-cut",
			1
		)
	end
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	pcall(
		print,
		string.format(
			"[SHy-KOTL] t=%.0f keeper_of_the_light illuminate-release secs=%.1f heroesPath=%d creepsPath=%d early=%s how=%s castWhy=%s spirit=%s switched=%s",
			now,
			secs,
			X.CountInWave(X.EnemyHeroPoints(), state.origin, state.aim, length, radius),
			X.CountInWave(X.EnemyCreepPoints(), state.origin, state.aim, length, radius),
			state.early and "yes" or "no",
			how,
			tostring(state.why),
			state.spirit and "yes" or "no",
			state.switched and "yes" or "no"
		)
	)
end
-- A cast order for spell: group-skip leaves that spell alone for 1.5s, while Keeper turns, walks or winds it up.
function X.MarkOrder(spell)
	bot._kotlOrderAt = bot._kotlOrderAt or {}
	bot._kotlOrderAt[spell] = DotaTime()
end
-- An Illuminate End order: the release line says early=yes.
function X.MarkIlluminateEarly()
	if bot._kotlIllum ~= nil then
		bot._kotlIllum.early = true
	end
end
-- Blinding Light cast (#378): the branch that chose it and the enemy heroes inside its radius at the cast spot.
function X.LogBlindCast(why, location)
	X.MarkOrder("blinding_light")
	X.LogKotl(
		string.format(
			"blind-cast why=%s heroesIn=%d mode=%s target=%s",
			tostring(why),
			X.CountInCircle(X.EnemyHeroPoints(), location, blindingLightAbility:GetSpecialValueInt("radius")),
			X.ModeName(),
			X.ShortName(botTarget)
		),
		"blind"
	)
end
-- Blinded already: the debuff is modifier_keeper_of_the_light_blinding_light (its tooltip key
-- DOTA_Tooltip_modifier_keeper_of_the_light_blinding_light in the game's resource/localization/abilities_english.txt).
X.BLIND_MODIFIER = "modifier_keeper_of_the_light_blinding_light"
-- Fight-blind (#378, maintainer 2026-12-13: "do kotl use blinding light on team fights?"): in a fight his team takes,
-- the centre that blinds 2+ attacking enemy heroes, or an enemy core hitting our hero, and knocks them away from our
-- heroes (IlluminateRules.FightBlindChoice). Logs [SHy-KOTL] blind-fight; returns a Vector or nil.
function X.FightBlindAim(castRange, radius)
	if Fu.IsRetreating(bot) then
		return nil
	end
	local origin = bot:GetLocation()
	local allies = { { x = origin.x, y = origin.y } }
	for _, allyHero in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(allyHero)
			and allyHero ~= bot
			and not allyHero:IsIllusion()
			and Fu.IsInRange(bot, allyHero, 1200)
		then
			local location = allyHero:GetLocation()
			allies[#allies + 1] = { x = location.x, y = location.y }
		end
	end
	local fight = isGoingOnSomeone or (#allies >= 2 and (Fu.IsInTeamFight(bot, 1200) or Fu.IsDefending(bot)))
	if not fight then
		return nil
	end
	local team = bot:GetTeam()
	local enemies = {}
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange + radius)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsDisabled(enemyHero)
			and not enemyHero:HasModifier(X.BLIND_MODIFIER)
		then
			local attackTarget = enemyHero:GetAttackTarget()
			local hitsAlly = Fu.IsValidHero(attackTarget)
				and attackTarget:GetTeam() == team
				and not attackTarget:IsIllusion()
			local location = enemyHero:GetLocation()
			local target = nil
			if hitsAlly then
				local targetLocation = attackTarget:GetLocation()
				target = { x = targetLocation.x, y = targetLocation.y }
			end
			enemies[#enemies + 1] = {
				x = location.x,
				y = location.y,
				attacking = hitsAlly or Fu.IsAttacking(enemyHero),
				hitsAlly = hitsAlly,
				-- A right-clicking core: an estimated position 1-3 and a carry role (hero_roles_map).
				core = hitsAlly and Fu.IsCore(enemyHero) and HeroRoles.IsCarry(enemyHero:GetUnitName()),
				name = X.ShortName(enemyHero),
				target = target,
			}
		end
	end
	if #enemies == 0 then
		return nil
	end
	local choice = X.FightBlindChoice({
		fight = true,
		origin = { x = origin.x, y = origin.y },
		castRange = castRange,
		radius = radius,
		mana = bot:GetMana(),
		cost = blindingLightAbility:GetManaCost(),
		illuminateCost = illuminateAbility:IsTrained() and illuminateAbility:GetManaCost() or 0,
		enemies = enemies,
		allies = allies,
	})
	if choice == nil then
		return nil
	end
	X.LogKotl(
		string.format(
			"blind-fight heroesIn=%d attackers=%d core=%s rule=%s allies=%d mode=%s",
			choice.heroesIn,
			choice.attackers,
			choice.core or "none",
			choice.rule,
			#allies - 1,
			X.ModeName()
		),
		"blind-fight",
		5
	)
	return Vector(choice.x, choice.y, origin.z)
end
-- Spirit Form cast (#378): why (IlluminateRules.SpiritFormWhy, or kill for the old target rule), the enemy heroes
-- near, the mode and the mana share. One cast per 75s+ cooldown, so no throttle beyond LogKotl's.
function X.LogSpiritForm(why, enemies)
	X.LogKotl(
		string.format(
			"spirit-form why=%s enemies=%d mode=%s mp=%.2f",
			tostring(why),
			enemies or 0,
			X.ModeName(),
			bot:GetMana() / math.max(1, bot:GetMaxMana())
		),
		"spirit-form"
	)
end
-- The ability Keeper is casting or channelling, for why=casting / channel.
function X.ActiveAbilityName()
	local activeAbility = bot:GetCurrentActiveAbility()
	if activeAbility == nil or activeAbility:IsNull() then
		return "none"
	end
	return activeAbility:GetName()
end
-- What keeps Keeper from casting when Fu.CanNotUseAbility(bot) is true.
function X.BusyReason()
	if bot:IsChanneling() then
		return "channel"
	elseif bot:IsSilenced() then
		return "silenced"
	elseif bot:IsStunned() or bot:IsHexed() or bot:IsNightmared() then
		return "disabled"
	elseif bot:IsCastingAbility() or bot:IsUsingAbility() then
		return "casting"
	elseif Fu.HasQueuedAction(bot) then
		return "queued"
	end
	return "busy"
end
-- Off cooldown, trained and shown: castable but for mana or Keeper's own state.
function X.SpellReady(ability)
	return ability ~= nil
		and not ability:IsNull()
		and ability:IsTrained()
		and not ability:IsHidden()
		and ability:IsCooldownReady()
end
-- group-skip (#378): 2+ visible enemy heroes in reach of a ready Illuminate (one wave path within range) or
-- Blinding Light (one radius within cast range) and nothing cast this think. why= is what kept it: Keeper's state
-- (channel, silenced, ...), mana, or "no-branch" (every Consider* said no). Checked at most twice a second, printed
-- at most once per 5s per spell.
function X.LogGroupSkip(why)
	local now = DotaTime()
	if now < (bot._kotlGroupCheckAt or -999) or not bot:IsAlive() then
		return
	end
	bot._kotlGroupCheckAt = now + 0.5
	local points = X.EnemyHeroPoints()
	if #points < 2 then
		return
	end
	local origin = bot:GetLocation()
	for _, spell in ipairs({ "illuminate", "blinding_light" }) do
		local ability = spell == "illuminate" and illuminateAbility or blindingLightAbility
		if X.SpellReady(ability) and now - ((bot._kotlOrderAt or {})[spell] or -999) >= 1.5 then
			local heroes
			if spell == "illuminate" then
				heroes = X.BestWaveCount(
					points,
					origin,
					ability:GetSpecialValueInt("range"),
					ability:GetSpecialValueInt("radius")
				)
			else
				heroes = X.BestCircleCount(
					points,
					origin,
					Fu.GetProperCastRange(false, bot, ability:GetCastRange()),
					ability:GetSpecialValueInt("radius")
				)
			end
			if heroes >= 2 then
				local reason = why
				if Fu.CanNotUseAbility(bot) then
					reason = X.BusyReason()
				elseif not ability:IsFullyCastable() then
					reason = "mana"
				end
				X.LogKotl(
					string.format(
						"group-skip spell=%s heroes=%d why=%s mode=%s target=%s active=%s mana=%d%% hp=%.2f",
						spell,
						heroes,
						reason,
						X.ModeName(),
						X.ShortName(botTarget),
						X.ActiveAbilityName(),
						math.floor(100 * bot:GetMana() / math.max(1, bot:GetMaxMana())),
						bot:GetHealth() / math.max(1, bot:GetMaxHealth())
					),
					"group-skip:" .. spell,
					5
				)
			end
		end
	end
end
function X.SkillsComplement()
	X.Evidence(X.TrackIlluminate)
	-- Illuminate is channelled, and CanNotUseAbility() is true for the whole channel (IsChanneling), so
	-- the early release (Illuminate End) further down was never reached outside Spirit Form. Check it
	-- here, before that early return, while Keeper is channelling.
	if bot:IsChanneling() and Fu.CanCastAbility(illuminateEndAbility) then
		-- The outpost hold keeps every other mode off him while he channels (X.HeldIlluminateStep); a retreat or a
		-- beating ends the channel here instead, with the wave released.
		local abortWhy, abortExtra = X.ChannelAbortWhy()
		if abortWhy ~= nil then
			X.lastRelease = X.ChannelNumbers()
			X.ReleaseIlluminate(
				bot.illuminate_status ~= nil and bot.illuminate_status[1] or "other",
				abortWhy,
				abortExtra
			)
			return
		end
		local releaseDesire, releaseWhy, releaseReason = X.ConsiderIlluminateEnd()
		if releaseDesire > 0 then
			X.ReleaseIlluminate(releaseWhy, releaseReason)
			return
		end
	end
	-- A TP he would die in is cut here, before the channel return below (#378 game 240).
	if X.ConsiderTpAbort() then
		return
	end
	if Fu.CanNotUseAbility(bot) then
		X.Evidence(X.LogGroupSkip, "busy")
		return
	end
	isGoingOnSomeone = Fu.IsGoingOnSomeone(bot)
	isAttacking = Fu.IsAttacking(bot)
	illuminateAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_illuminate"),
		"keeper_of_the_light_illuminate",
		"keeper_of_the_light"
	)
	illuminateEndAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_illuminate_end"),
		"keeper_of_the_light_illuminate_end",
		"keeper_of_the_light"
	)
	blindingLightAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_blinding_light"),
		"keeper_of_the_light_blinding_light",
		"keeper_of_the_light"
	)
	chakraMagicAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_chakra_magic"),
		"keeper_of_the_light_chakra_magic",
		"keeper_of_the_light"
	)
	solarBindAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_radiant_bind"),
		"keeper_of_the_light_radiant_bind",
		"keeper_of_the_light"
	)
	willOWispAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_will_o_wisp"),
		"keeper_of_the_light_will_o_wisp",
		"keeper_of_the_light"
	)
	spiritFormAbility = SafeAbility(
		bot:GetAbilityByName("keeper_of_the_light_spirit_form"),
		"keeper_of_the_light_spirit_form",
		"keeper_of_the_light"
	)
	nearbyAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	nearbyEnemies = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	botTarget = Fu.GetProperTarget(bot)
	spiritFormDesire = X.ConsiderSpiritForm()
	if spiritFormDesire > 0 then
		bot:Action_UseAbility(spiritFormAbility)
		return
	end
	solarBindDesire, solarBindTarget = X.ConsiderSolarBind()
	if solarBindDesire > 0 then
		bot:Action_UseAbilityOnEntity(solarBindAbility, solarBindTarget)
		return
	end
	willOWispDesire, willOWispLocation = X.ConsiderWillOWisp()
	if willOWispDesire > 0 then
		bot:Action_UseAbilityOnLocation(willOWispAbility, willOWispLocation)
		return
	end
	local blindingLightWhy
	blindingLightDesire, blindingLightLocation, blindingLightWhy = X.ConsiderBlindingLight()
	if blindingLightDesire > 0 then
		X.Evidence(X.LogBlindCast, blindingLightWhy, blindingLightLocation)
		bot:Action_UseAbilityOnLocation(blindingLightAbility, blindingLightLocation)
		return
	end
	local illuminateEndWhy, illuminateEndReason
	illuminateEndDesire, illuminateEndWhy, illuminateEndReason = X.ConsiderIlluminateEnd()
	if illuminateEndDesire > 0 then
		X.ReleaseIlluminate(illuminateEndWhy, illuminateEndReason)
		return
	end
	-- An Illuminate decided earlier and waiting for the outpost hold (X.HeldIlluminateStep).
	if bot._kotlHeld ~= nil then
		local heldStep = X.HeldIlluminateStep()
		if heldStep == "wait" then
			return
		elseif heldStep == "cast" then
			local held = bot._kotlHeld
			bot._kotlHeld = nil
			bot.illuminate_status = held.status
			X.CastIlluminate(held.why, held.location, true)
			return
		end
	end
	local illuminateWhy
	illuminateDesire, illuminateLocation, illuminateWhy = X.ConsiderIlluminate()
	-- #378 game 122: no channel of his own while heroes are killing him (it would be released at once). Game 130: the
	-- same release rules, checked over IlluminateRules.CAST_HIT_WINDOW (X.CastSkipWhy).
	if illuminateDesire > 0 and not bot:HasModifier("modifier_keeper_of_the_light_spirit_form") then
		local skipWhy, dangerWhy, dangerTtd, dangerHp = X.CastSkipWhy(illuminateWhy)
		if skipWhy ~= nil then
			X.LogKotl(
				string.format(
					"illuminate-skip why=%s danger=%s castWhy=%s ttd=%.1f hp=%.2f mode=%s",
					skipWhy,
					tostring(dangerWhy),
					tostring(illuminateWhy),
					dangerTtd or 99,
					dangerHp,
					X.ModeName()
				),
				"illuminate-skip-" .. skipWhy,
				2
			)
			bot.illuminate_status = nil
			illuminateDesire = 0
		end
	end
	if illuminateDesire > 0 then
		if X.NeedsCastHold() then
			X.AskCastHold(illuminateWhy, illuminateLocation)
			return
		end
		X.CastIlluminate(illuminateWhy, illuminateLocation, false)
		return
	end
	local chakraMagicWhy
	chakraMagicDesire, chakraMagicTarget, chakraMagicWhy = X.ConsiderChakraMagic()
	if chakraMagicDesire > 0 then
		if DotaTime() >= (bot._kotlChakraLogAt or -999) then
			bot._kotlChakraLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-KOTL] t=%.0f keeper_of_the_light chakra target=%s why=%s target-mana=%d%% own-mana=%d%%",
					DotaTime(),
					chakraMagicTarget == bot and "self"
						or (string.gsub(chakraMagicTarget:GetUnitName(), "npc_dota_hero_", "")),
					tostring(chakraMagicWhy),
					math.floor(100 * chakraMagicTarget:GetMana() / math.max(1, chakraMagicTarget:GetMaxMana())),
					math.floor(100 * bot:GetMana() / math.max(1, bot:GetMaxMana()))
				)
			)
		end
		bot:Action_UseAbilityOnEntity(chakraMagicAbility, chakraMagicTarget)
		return
	end
	X.Evidence(X.LogGroupSkip, "no-branch")
end
-- The Illuminate order: the #378 cast line, the wave's line for the early release (from here: in Spirit Form the
-- spirit stays here), and whether it went out under the outpost hold (the illuminate-cut line).
function X.CastIlluminate(why, location, held)
	X.Evidence(X.LogIlluminateCast, why, location)
	local status = bot.illuminate_status
	if status ~= nil then
		status.origin = bot:GetLocation()
		status.aim = location
		-- A lane harass keeps the enemy lane creeps in its path, for the wave clear when the hero leaves (#378,
		-- game 335: IlluminateRules.LaneHarassReleaseWhy). One creep query per cast order.
		if status[1] == "lane-harass" then
			status.units = X.LaneCreepsInWave(status.origin, location)
			status.switched = nil
		end
	end
	if bot._kotlIllum ~= nil then
		bot._kotlIllum.held = held
		bot._kotlIllum.castMode = X.ModeName()
	end
	bot._kotlRetreatAtCast = X.RetreatWanted()
	bot:Action_UseAbilityOnLocation(illuminateAbility, location)
	illuminateCastTime = DotaTime()
end
-- Modes whose Think is ours for Keeper: they give no order while he channels (OhaCastGuard in SafeCall). Valve's
-- attack, roam and defend-ally modes are not, and their next order cuts the channel (#378 game 121: 19 of 30 engage
-- waves cut in 0.3s or less, all in attack, defend_ally or roam; the engages in team_roam ran 1.7s and 3.0s, and the
-- waves in push and defend ran the full 3s).
local ourThinkModes = nil
function X.OurThinkMode(mode)
	if ourThinkModes == nil then
		ourThinkModes = {}
		for _, name in ipairs({
			"LANING",
			"FARM",
			"PUSH_TOWER_TOP",
			"PUSH_TOWER_MID",
			"PUSH_TOWER_BOT",
			"DEFEND_TOWER_TOP",
			"DEFEND_TOWER_MID",
			"DEFEND_TOWER_BOT",
			"ASSEMBLE",
			"RUNE",
			"SECRET_SHOP",
			"WARD",
			"ROSHAN",
			"TEAM_ROAM",
		}) do
			local id = _G["BOT_MODE_" .. name]
			if id ~= nil then
				ourThinkModes[id] = true
			end
		end
		ourThinkModes[BOT_MODE_OUTPOST or 26] = true
	end
	return ourThinkModes[mode] == true or mode == BOT_MODE_ATTACK and bot._ohaAttackOverride == true
end
-- Keeper channels it himself (not in Spirit Form, where a spirit does) under one of Valve's modes: hold first.
function X.NeedsCastHold()
	return not bot:HasModifier("modifier_keeper_of_the_light_spirit_form") and not X.OurThinkMode(bot:GetActiveMode())
end
-- The retreat mode wants him out (mode_retreat_generic.lua's bot._retreatDesireNow, fresh within 1s; as Ringmaster).
function X.RetreatWanted()
	return (bot._retreatDesireNow or 0) >= 0.5 and DotaTime() - (bot._retreatDesireAt or -99) < 1.0
end
-- Hold first, cast a moment later (the Puck / Ringmaster pattern, hero_puck.lua, hero_ringmaster.lua): the decision
-- is kept (bot._kotlHeld) and the outpost mode asked to hold him (bot._kotlHoldWantAt, mode_outpost_generic.lua), so
-- no mode gives an order once the channel starts. Mode desires are read about 3 times a second.
function X.AskCastHold(why, location)
	local now = DotaTime()
	bot._kotlHeld = {
		at = now,
		why = why,
		location = location,
		status = bot.illuminate_status,
		mode = X.ModeName(),
		retreat0 = X.RetreatWanted(),
	}
	bot._kotlHoldWantAt = now
	X.LogKotl(string.format("illuminate-hold ask why=%s mode=%s", tostring(why), X.ModeName()), "illuminate-hold", 2)
end
-- A held Illuminate: "wait", "cast" (the hold is on, or HOLD_WAIT is over: the order goes anyway, as without the
-- outpost mode) or "drop" (too old, Illuminate not castable, the target left, or the retreat mode started wanting him
-- after the ask).
function X.HeldIlluminateStep()
	local held = bot._kotlHeld
	local now = DotaTime()
	local age = now - held.at
	local step = IlluminateRules.HoldStep(X.OurThinkMode(bot:GetActiveMode()), age, IlluminateRules.HOLD_WAIT)
	local reason = step == "drop" and "old" or nil
	-- The cast check's danger why (#378 game 136: "falling" shows on the drop line too).
	local dangerWhy = nil
	local kind = held.status ~= nil and held.status[1] or nil
	if reason == nil and not Fu.CanCastAbility(illuminateAbility) then
		reason = "not-castable"
	elseif reason == nil and now - (bot._kotlDangerAt or -99) < 1.0 then
		-- Heroes are killing him (#378 game 122); the outpost hold drops on the same rule (bot._kotlDangerAt).
		reason = "danger"
	elseif reason == nil and X.CastSkipWhy(kind) ~= nil then
		-- The same cast check as an unheld cast (#378 game 130): danger, or a hit before a lane-harass cast.
		reason, dangerWhy = X.CastSkipWhy(kind)
	elseif reason == nil and not held.retreat0 and X.RetreatWanted() then
		reason = "retreat"
	elseif reason == nil and kind == "base-defend" and X.EnemyHeroTooClose() then
		reason = "close"
	elseif reason == nil and (kind == "engage" or kind == "kill") then
		local target = held.status[2]
		if
			Fu.IsValidHero(target)
			and target:CanBeSeen()
			and Fu.IsInRange(bot, target, illuminateAbility:GetSpecialValueInt("range"))
		then
			held.location = target:GetLocation()
		else
			reason = "target"
		end
	end
	if reason ~= nil then
		X.LogKotl(
			string.format(
				"illuminate-hold drop why=%s reason=%s danger=%s age=%.2f mode=%s",
				tostring(held.why),
				reason,
				dangerWhy or "-",
				age,
				X.ModeName()
			),
			"illuminate-hold-drop",
			2
		)
		bot._kotlHeld = nil
		bot._kotlHoldWantAt = nil
		return "drop"
	end
	if step == "cast" then
		X.LogKotl(
			string.format(
				"illuminate-hold cast why=%s waited=%.2f from=%s mode=%s",
				tostring(held.why),
				age,
				tostring(held.mode),
				X.ModeName()
			),
			"illuminate-hold-cast",
			2
		)
	end
	return step
end
-- Ends Keeper's own channel early (the wave goes out with the damage so far), as why and an extra log text:
-- heroes are killing him (danger: IlluminateRules.DangerWhy, any cast), the retreat mode started wanting him out
-- after the cast, he is low and an enemy hero hits him, or an enemy hero walks up to a base-defend channel. Whether a
-- channel cut by an order also sends the wave is unverified; Illuminate End does send it.
function X.ChannelAbortWhy()
	if X.ActiveAbilityName() ~= "keeper_of_the_light_illuminate" then
		return nil
	end
	-- Danger first, for any cast (the cast state below comes from the evidence log and may be missing).
	local state = bot._kotlIllum
	local now = DotaTime()
	local maxChannel = X.MaxChannel()
	local castAt = state ~= nil and state.castAt or nil
	if castAt == nil and now - illuminateCastTime <= maxChannel + 0.5 then
		castAt = illuminateCastTime
	end
	local dangerWhy, dangerTtd, dangerHp = X.Danger(IlluminateRules.ChannelLeft(castAt, now, maxChannel))
	if dangerWhy ~= nil then
		return "danger", string.format("danger=%s ttd=%.1f hp=%.2f", dangerWhy, dangerTtd or 99, dangerHp)
	end
	if state == nil or state.castAt == nil then
		return nil
	end
	if X.RetreatWanted() and not bot._kotlRetreatAtCast then
		return "retreat"
	end
	if Fu.GetHP(bot) < 0.3 and bot:WasRecentlyDamagedByAnyHero(1.0) then
		return "hurt"
	end
	-- A base-defend wave is cast from a retreat too (the retreat rule above can't fire then): it was only safe while
	-- no enemy hero was within 700 of him.
	local status = bot.illuminate_status
	if status ~= nil and status[1] == "base-defend" and X.EnemyHeroTooClose() then
		return "close"
	end
	-- A lane-harass wave was only safe while no enemy hero could reach him (attack range + 300).
	if status ~= nil and status[1] == "lane-harass" then
		if X.EnemyReachMargin() <= 0 then
			return "close"
		end
		-- Only a hit since the cast (#378 game 130: 3 releases at secs=0.0 dmg=0 on a hit from before it).
		local hitWindow = IlluminateRules.ReleaseHitWindow(now - state.castAt)
		if hitWindow ~= nil and bot:WasRecentlyDamagedByAnyHero(hitWindow) then
			return "hit"
		end
	end
	return nil
end
-- Illuminate's full channel (datafeed hero 90: max_channel_time 3).
function X.MaxChannel()
	if illuminateAbility == nil or illuminateAbility:IsNull() then
		return 3
	end
	return illuminateAbility:GetSpecialValueFloat("max_channel_time")
end
-- #378 game 122: is his own channel too dangerous (IlluminateRules.DangerWhy), with remaining seconds of it left?
-- The HP samples are last_will.lua's (bot._lastWillHp, taken every think for every bot). Returns why (nil: safe),
-- ttd (nil: not losing HP) and the HP ratio.
-- hitWindow: how far back a hero hit counts (1s while he channels; IlluminateRules.CAST_HIT_WINDOW before a cast).
function X.Danger(remaining, hitWindow)
	local now = DotaTime()
	local health = bot:GetHealth()
	local hp = health / math.max(1, bot:GetMaxHealth())
	local ttd = LastWillRules.SecondsToDie(bot._lastWillHp, now, health)
	local why = IlluminateRules.DangerWhy({
		heroHit = bot:WasRecentlyDamagedByAnyHero(hitWindow or 1.0),
		enemyNear = X.EnemyHeroNear(),
		hp = hp,
		ttd = ttd,
		drops = LastWillRules.Drops(bot._lastWillHp, now, health),
		remaining = remaining,
	})
	return why, ttd, hp
end
-- A visible real enemy hero within IlluminateRules.ENEMY_NEAR_RANGE (#378 game 133).
function X.EnemyHeroNear()
	for _, enemyHero in pairs(bot:GetNearbyHeroes(IlluminateRules.ENEMY_NEAR_RANGE, true, BOT_MODE_NONE)) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemyHero) then
			return true
		end
	end
	return false
end
-- #378 game 240 (t=2775-2783): he TP'd for Roshan from the Radiant base, the outpost hold kept him in the TP while
-- three heroes took him from 0.95 to 0.56, and he died at t=2783. A TP he dies in before it lands
-- (IlluminateRules.TpAbortWhy) is cut here by a stop and a move home. Dropping the hold alone would leave him in the
-- TP: none of our mode Thinks runs while he channels (OhaCastGuard), and Valve's retreat Think leaves a TP alone
-- (retreat_rules.lua, game 064). 1.5s later a tp-abort-after line shows whether the TP ended and he moved. Returns
-- true when it gave the move. last_will.lua breaks a TP on the same test (LastWillRules.TpBreak), but only for a save
-- cast when he dies within 1.5s under half HP; it runs earlier in the item think and keeps the frame for its cast.
function X.ConsiderTpAbort()
	local now = DotaTime()
	local abort = bot._kotlTpAbort
	if abort ~= nil then
		if now - abort.at >= 1.5 then
			bot._kotlTpAbort = nil
			if now - abort.at < 5 then
				X.LogKotl(
					string.format(
						"tp-abort-after channel=%s tp=%s moved=%.0f hp=%.2f mode=%s",
						bot:IsChanneling() and "yes" or "no",
						bot:HasModifier("modifier_teleporting") and "yes" or "no",
						GetUnitToLocationDistance(bot, abort.from),
						bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
						X.ModeName()
					),
					"tp-abort-after",
					0
				)
			end
		end
		return false
	end
	if not bot:IsChanneling() or not bot:HasModifier("modifier_teleporting") then
		return false
	end
	local health = bot:GetHealth()
	-- The TP's own time left: longer than the scroll's 3s when allies TP to the same spot first (abilities_english.txt,
	-- item_tpscroll_Note0). Read as last_will.lua reads it on the bot itself; its tp-break lines show sane values
	-- (tpLeft 1.57-2.40 in 4 lines of the kept match logs). The line prints it next to the item's channel time.
	local tpLeft = nil
	local tpIndex = bot:GetModifierByName("modifier_teleporting")
	if tpIndex ~= nil and tpIndex >= 0 then
		tpLeft = bot:GetModifierRemainingDuration(tpIndex)
	end
	local ttd = LastWillRules.SecondsToDie(bot._lastWillHp, now, health)
	-- Under Shallow Grave / False Promise he lives at least as long as the buff, as in last_will.lua's TP break (#375;
	-- game 136 t=1400: his TP home at 0.11 HP under Shallow Grave).
	if ttd ~= nil then
		ttd = math.max(ttd, Fu.SaveBuffLeft(bot))
	end
	local drops = LastWillRules.Drops(bot._lastWillHp, now, health)
	local why, skipWhy = IlluminateRules.TpAbortWhy({
		heroHit = bot:WasRecentlyDamagedByAnyHero(1.0),
		ttd = ttd,
		drops = drops,
		tpLeft = tpLeft,
		-- Rupture or a Minefield Sign on him (hold_still.lua keeps bot._holdStill while one is): a walk costs HP.
		moveCosts = bot._holdStill ~= nil,
	})
	if why == nil then
		if skipWhy ~= nil then
			X.LogKotl(
				string.format(
					"tp-abort-skip why=%s hold=%s ttd=%.1f tpLeft=%.1f hp=%.2f drops=%d",
					skipWhy,
					tostring(bot._holdStill.why),
					ttd,
					tpLeft,
					health / math.max(1, bot:GetMaxHealth()),
					drops
				),
				"tp-abort-skip",
				3
			)
		end
		return false
	end
	bot._kotlTpAbort = { at = now, from = bot:GetLocation() }
	-- Game 243: a move order alone did not end the TP (t=2410 and t=3817: tp-abort-after channel=yes, or the TP
	-- landed). main's retreat-TP cancel (Usage.WatchRetreatTp) clears the actions first: 84 of its tp-cancel why=reach
	-- lines with over 0.7s of the TP left read tp-cancel-result stopped=yes 0.5s later (kept match logs, 2026-12-28),
	-- where a bare move (the fight-TP cancel) ended it in 8 of 16.
	bot:Action_ClearActions(true)
	bot:Action_MoveToLocation(Fu.GetTeamFountain())
	-- The outpost mode is still the active one until its desire is read again (without the channel its hold ends):
	-- its Think gives no order meanwhile, so the move stands (the Alchemist pattern).
	bot._outpostHoldUntil = now + 0.5
	local item, channel = "-", -1
	local active = bot:GetCurrentActiveAbility()
	if active ~= nil and not active:IsNull() then
		item = active:GetName()
		local okChannel, channelTime = pcall(active.GetChannelTime, active)
		if okChannel and type(channelTime) == "number" then
			channel = channelTime
		end
	end
	X.LogKotl(
		string.format(
			"tp-abort why=%s ttd=%.1f tpLeft=%.1f diesEarly=%.1f channel=%.1f item=%s hp=%.2f drops=%d heroes=%d",
			why,
			ttd,
			tpLeft,
			tpLeft - ttd,
			channel,
			item,
			health / math.max(1, bot:GetMaxHealth()),
			drops,
			#bot:GetNearbyHeroes(IlluminateRules.ENEMY_NEAR_RANGE, true, BOT_MODE_NONE)
		),
		"tp-abort",
		0
	)
	return true
end
-- #378 game 130: would the release rules end a channel cast now at once? IlluminateRules.CastSkipWhy over
-- IlluminateRules.CAST_HIT_WINDOW. Returns skip why ("danger", "hit" or nil), the danger why, ttd and the HP ratio.
function X.CastSkipWhy(castWhy)
	local now = DotaTime()
	local health = bot:GetHealth()
	local hp = health / math.max(1, bot:GetMaxHealth())
	local ttd = LastWillRules.SecondsToDie(bot._lastWillHp, now, health)
	local skipWhy, dangerWhy = IlluminateRules.CastSkipWhy({
		castWhy = castWhy,
		heroHit = bot:WasRecentlyDamagedByAnyHero(IlluminateRules.CAST_HIT_WINDOW),
		enemyNear = X.EnemyHeroNear(),
		hp = hp,
		ttd = ttd,
		drops = LastWillRules.Drops(bot._lastWillHp, now, health),
		remaining = X.MaxChannel(),
	})
	return skipWhy, dangerWhy, ttd, hp
end
-- A visible real enemy hero within IlluminateRules.BASE_DEFEND_SAFE of Keeper himself (not the spirit's spot).
function X.EnemyHeroTooClose()
	if bot:HasModifier("modifier_keeper_of_the_light_spirit_form") then
		return false
	end
	for _, enemyHero in pairs(bot:GetNearbyHeroes(IlluminateRules.BASE_DEFEND_SAFE, true, BOT_MODE_NONE)) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemyHero) then
			return true
		end
	end
	return false
end
-- secs, dmg and kills of the channel so far, for the illuminate-end line.
function X.ChannelNumbers()
	local state = bot._kotlIllum
	local elapsed = DotaTime() - (state ~= nil and state.castAt or illuminateCastTime)
	return {
		secs = elapsed,
		dmg = IlluminateRules.DamageSoFar(
			elapsed,
			illuminateAbility:GetSpecialValueFloat("max_channel_time"),
			illuminateAbility:GetSpecialValueInt("total_damage")
		),
		kills = 0,
	}
end
function X.ConsiderIlluminate()
	if not Fu.CanCastAbility(illuminateAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, illuminateAbility:GetCastRange())
	local illuminateRange = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local damage = illuminateAbility:GetSpecialValueInt("total_damage")
	local manaAfterCast = Fu.GetManaAfter(illuminateAbility:GetManaCost())
	-- Illuminate is ready, so any earlier wave is over: drop its status, or a stale "kill"/"laning"
	-- target could release this new cast early (only the kill and laning branches set a new status).
	bot.illuminate_status = nil
	-- Spirit Form: a spirit channels Illuminate and the wave heals allies in its path (datafeed Spirit Form;
	-- 7.42 illuminate_heal 60, +40 with Shard). It was only aimed at enemies and creeps (#47). Aim it at the
	-- lowest ally under hero attack within the wave range (CastRules.SpiritIlluminateHealWorth).
	local inSpiritForm = bot:HasModifier("modifier_keeper_of_the_light_spirit_form")
	if inSpiritForm then
		local healTarget, healHp = nil, math.huge
		for _, allyHero in pairs(nearbyAllies or {}) do
			if
				Fu.IsValidHero(allyHero)
				and allyHero ~= bot
				and not allyHero:IsIllusion()
				and Fu.IsInRange(bot, allyHero, illuminateRange - 200)
				and Fu.GetHP(allyHero) < healHp
				and CastRules.SpiritIlluminateHealWorth(
					Fu.GetHP(allyHero),
					allyHero:WasRecentlyDamagedByAnyHero(2),
					inSpiritForm
				)
			then
				healTarget, healHp = allyHero, Fu.GetHP(allyHero)
			end
		end
		if healTarget ~= nil then
			local healSkip = IlluminateRules.SpiritHealSkipWhy({
				hp = Fu.GetHP(bot),
				enemyNear = X.EnemyHeroNear(),
				retreat = bot:GetActiveMode() == BOT_MODE_RETREAT,
			})
			if healSkip ~= nil then
				X.LogKotl(
					string.format(
						"spirit-heal-skip why=%s hp=%.2f ally=%s mode=%s",
						healSkip,
						Fu.GetHP(bot),
						(string.gsub(healTarget:GetUnitName(), "npc_dota_hero_", "")),
						X.ModeName()
					),
					"spirit-heal-skip",
					2
				)
				healTarget = nil
			end
		end
		if healTarget ~= nil then
			if DotaTime() >= (bot._ohaSpiritHealLogAt or -999) then
				bot._ohaSpiritHealLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-KOTL] t=%.0f keeper_of_the_light spirit-heal ally=%s allyHp=%.2f",
						DotaTime(),
						(string.gsub(healTarget:GetUnitName(), "npc_dota_hero_", "")),
						healHp
					)
				)
			end
			return BOT_ACTION_DESIRE_HIGH, healTarget:GetLocation(), "spirit-heal"
		end
	end
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, illuminateRange)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
		then
			if
				Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
				and not Fu.IsRunning(enemyHero)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
				and not enemyHero:HasModifier("modifier_troll_warlord_battle_trance")
			then
				bot.illuminate_status = { "kill", enemyHero }
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation(), "kill"
			end
			if Fu.IsInEtherealForm(enemyHero) or enemyHero:HasModifier("modifier_keeper_of_the_light_radiant_bind") then
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation(), "bound"
			end
		end
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, illuminateRange)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			bot.illuminate_status = { "engage", botTarget }
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "engage"
		end
	end
	-- Base defend (#378 game 122, 36:16-36:54): a defend, or a retreat near our high ground, with 2+ enemy heroes in
	-- one wave path and none close to Keeper: through the most heroes (X.BaseDefendAim).
	local baseDefendAim, baseDefendHeroes = X.BaseDefendAim()
	if baseDefendAim ~= nil then
		bot.illuminate_status = { "base-defend", nil, units = baseDefendHeroes }
		return BOT_ACTION_DESIRE_HIGH, baseDefendAim, "base-defend"
	end
	-- Lane harass (#378, maintainer game 124): an enemy hero in reach, Keeper out of everyone's reach. Core or
	-- support; the no-core-nearby rule below is for the creep branches only (the core's last hits).
	if Fu.IsLaning(bot) then
		local harassAim, harassHero = X.LaneHarassAim()
		if harassAim ~= nil then
			bot.illuminate_status = { "lane-harass", harassHero }
			return BOT_ACTION_DESIRE_HIGH, harassAim, "lane-harass"
		end
	end
	if Fu.IsFarming(bot) and manaAfterCast > 0.25 then
		local nearbyCreeps = bot:GetNearbyCreeps(800, true)
		if
			#nearbyCreeps >= 3
			and Fu.IsValid(nearbyCreeps[1])
			and Fu.CanBeAttacked(nearbyCreeps[1])
			and not Fu.IsRunning(nearbyCreeps[1])
		then
			local aoeLocation = bot:FindAoELocation(true, false, nearbyCreeps[1]:GetLocation(), 0, radius, 0, 0)
			if aoeLocation.count >= 3 or aoeLocation.count >= 2 and nearbyCreeps[1]:IsAncientCreep() then
				-- Not while the farm mode walks him home (#519, game 242 t=2791: CastRules.IlluminateFarmBlock).
				local farmBlock = CastRules.IlluminateFarmBlock({
					withdraw = DotaTime() < (bot._farmWithdrawUntil or -1),
					retreat = bot:GetActiveMode() == BOT_MODE_RETREAT,
				})
				if farmBlock ~= nil then
					if DotaTime() >= (bot._kotlFarmSkipLogAt or -999) then
						bot._kotlFarmSkipLogAt = DotaTime() + 3
						pcall(
							print,
							string.format(
								"[SHy-KOTL] t=%.0f keeper_of_the_light illuminate-farm-skip why=%s creeps=%d mode=%d hp=%.2f",
								DotaTime(),
								farmBlock,
								aoeLocation.count,
								bot:GetActiveMode(),
								Fu.GetHP(bot)
							)
						)
					end
					return BOT_ACTION_DESIRE_NONE, 0
				end
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "farm"
			end
		end
	end
	local laneCreeps = bot:GetNearbyLaneCreeps(800, true)
	-- Wave clear in a push or defend (#378, game 122: 13 in 22 minutes). The old rule wanted the first creep
	-- standing still, and a marching wave never is; it now aims where the wave will be (X.WaveClearAim).
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		-- A defend looks up to the wave's reach (IlluminateRules.WaveSearchRange): past the rim a wave meeting our
		-- creeps 1200-1600 out was never aimed at (maintainer, game 124, 37:00).
		local waveAim, waveCreeps = X.WaveClearAim(3, IlluminateRules.WaveSearchRange(Fu.IsDefending(bot)))
		if waveAim ~= nil then
			bot.illuminate_status = { "wave", nil, units = waveCreeps }
			return BOT_ACTION_DESIRE_HIGH, waveAim, "wave"
		end
	end
	if
		Fu.IsLaning(bot)
		and (Fu.IsCore(bot) or not Fu.IsCore(bot) and not Fu.IsThereCoreNearby(1200))
		and manaAfterCast > 0.28
	then
		local killableCreeps = {}
		local enemyTowers = bot:GetNearbyTowers(1600, true)
		for _, creep in pairs(laneCreeps) do
			if
				Fu.IsValid(creep)
				and Fu.IsKeyWordUnit("ranged", creep)
				and Fu.CanBeAttacked(creep)
				and not Fu.IsRunning(creep)
				and Fu.CanKillTarget(creep, damage, DAMAGE_TYPE_MAGICAL)
			then
				if
					Fu.IsValidHero(nearbyEnemies[1])
					and not Fu.IsSuspiciousIllusion(nearbyEnemies[1])
					and GetUnitToUnitDistance(creep, nearbyEnemies[1]) <= 600
					and (
						#enemyTowers == 0
						or Fu.IsValidBuilding(enemyTowers[1]) and GetUnitToUnitDistance(enemyTowers[1], creep) > 700
					)
				then
					bot.illuminate_status = { "laning", creep }
					return BOT_ACTION_DESIRE_HIGH, creep:GetLocation(), "laning-harass"
				end
			end
			if Fu.IsValid(creep) and Fu.CanKillTarget(creep, damage, DAMAGE_TYPE_MAGICAL) then
				table.insert(killableCreeps, creep)
			end
		end
		if #killableCreeps >= 2 then
			return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(killableCreeps), "laning-creeps"
		end
		-- Push the wave in lane when no enemy hero is there to punish it (#378, maintainer game 122: "he seems to
		-- not spam his skills enough to push/defend, even with full mana"): 3+ creeps in one path, half his mana
		-- left after the cast, and not into an enemy tower (it would only feed the enemy farm under it).
		if X.VisibleEnemyHeroCount() == 0 and manaAfterCast > 0.5 then
			local waveAim, waveCreeps = X.WaveClearAim(3)
			if waveAim ~= nil and not X.NearEnemyTower(waveAim, 1000) then
				bot.illuminate_status = { "wave", nil, units = waveCreeps }
				return BOT_ACTION_DESIRE_HIGH, waveAim, "wave"
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange)
			and Fu.CanBeAttacked(botTarget)
			and isAttacking
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "roshan"
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(botTarget, bot, castRange) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "tormentor"
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- Distance to our Ancient or the nearest of our standing tier-3 towers (the high ground).
function X.OurBaseDistance()
	local team = GetTeam()
	local best = math.huge
	local ancient = GetAncient(team)
	if ancient ~= nil then
		best = GetUnitToUnitDistance(bot, ancient)
	end
	for _, towerId in ipairs({ TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3 }) do
		local tower = GetTower(team, towerId)
		if tower ~= nil and Fu.IsValidBuilding(tower) then
			best = math.min(best, GetUnitToUnitDistance(bot, tower))
		end
	end
	return best
end
-- The smallest distance - (attack range + 300) over the visible enemy heroes: <= 0 means one can reach Keeper.
function X.EnemyReachMargin()
	local margin = math.huge
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemyHero) then
			margin = math.min(margin, GetUnitToUnitDistance(bot, enemyHero) - (enemyHero:GetAttackRange() + 300))
		end
	end
	return margin
end
-- Lane harass (IlluminateRules.LaneHarassOn): aim at the nearest visible enemy hero within 1450 whose wave path
-- reaches him, when Keeper is safe and has the mana. Returns aim, hero; or nil.
function X.LaneHarassAim()
	local origin = bot:GetLocation()
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local target, targetDist = nil, math.huge
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			local location = enemyHero:GetLocation()
			if dist < targetDist and IlluminateRules.InWave(location, origin, location, length, radius) then
				target, targetDist = enemyHero, dist
			end
		end
	end
	if target == nil then
		return nil
	end
	local keepCost = 0
	for _, ability in ipairs({ blindingLightAbility, chakraMagicAbility }) do
		if ability ~= nil and not ability:IsNull() and ability:IsTrained() then
			keepCost = keepCost + ability:GetManaCost()
		end
	end
	local margin = X.EnemyReachMargin()
	local mana, maxMana = bot:GetMana(), bot:GetMaxMana()
	local on, offWhy = IlluminateRules.LaneHarassOn({
		targetDist = targetDist,
		hp = Fu.GetHP(bot),
		margin = margin,
		underTower = X.NearEnemyTower(origin, 850),
		mana = mana,
		maxMana = maxMana,
		cost = illuminateAbility:GetManaCost(),
		keepCost = keepCost,
		-- In Spirit Form the spirit channels: no hit release, so a hit does not stop it.
		heroHit = not bot:HasModifier("modifier_keeper_of_the_light_spirit_form")
			and bot:WasRecentlyDamagedByAnyHero(IlluminateRules.CAST_HIT_WINDOW),
	})
	if not on then
		if offWhy == "hit" then
			-- #378 game 130: the release's hit rule would end it at once (3 at secs=0.0 dmg=0).
			X.LogKotl(
				string.format(
					"illuminate-skip why=hit castWhy=lane-harass target=%s dist=%.0f hp=%.2f mode=%s",
					X.ShortName(target),
					targetDist,
					Fu.GetHP(bot),
					X.ModeName()
				),
				"illuminate-skip-hit",
				3
			)
		end
		return nil
	end
	X.LogKotl(
		string.format(
			"illuminate why=lane-harass target=%s dist=%.0f mp=%.2f safe=%.0f",
			X.ShortName(target),
			targetDist,
			mana / math.max(1, maxMana),
			margin
		),
		"lane-harass",
		2
	)
	return target:GetLocation(), target
end
-- Base-defend Illuminate (IlluminateRules.BaseDefendOn, BestHeroAim): aim and the enemy heroes in the path, or nil.
-- The wave goes range 1550 at radius 400 (datafeed hero 90); the heroes are where they are now, creeps break a tie.
function X.BaseDefendAim()
	local defending = Fu.IsDefending(bot)
	local retreating = Fu.IsRetreating(bot)
	if not defending and not retreating then
		return nil
	end
	local origin = bot:GetLocation()
	local heroUnits, heroPoints, closest = {}, {}, math.huge
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
		then
			heroUnits[#heroUnits + 1] = enemyHero
			heroPoints[#heroPoints + 1] = enemyHero:GetLocation()
			closest = math.min(closest, GetUnitToUnitDistance(bot, enemyHero))
		end
	end
	if #heroPoints < IlluminateRules.BASE_DEFEND_HEROES then
		return nil
	end
	if
		not IlluminateRules.BaseDefendOn({
			defending = defending,
			retreating = retreating,
			baseDist = retreating and not defending and X.OurBaseDistance() or 0,
			closest = closest,
			spirit = bot:HasModifier("modifier_keeper_of_the_light_spirit_form"),
		})
	then
		return nil
	end
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local aim = IlluminateRules.BestHeroAim(
		heroPoints,
		X.EnemyCreepPoints(),
		origin,
		length,
		radius,
		IlluminateRules.BASE_DEFEND_HEROES
	)
	if aim == nil then
		return nil
	end
	local inPath = {}
	for i, point in ipairs(heroPoints) do
		if IlluminateRules.InWave(point, origin, aim, length, radius) then
			inPath[#inPath + 1] = heroUnits[i]
		end
	end
	return Vector(aim.x, aim.y, origin.z), inPath
end
-- Visible real enemy heroes within 1600 (nearbyEnemies).
function X.VisibleEnemyHeroCount()
	local count = 0
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) and enemyHero:CanBeSeen() then
			count = count + 1
		end
	end
	return count
end
function X.NearEnemyTower(location, range)
	for _, tower in pairs(bot:GetNearbyTowers(1600, true)) do
		if Fu.IsValidBuilding(tower) and GetUnitToLocationDistance(tower, location) <= range then
			return true
		end
	end
	return false
end
-- Where a creep will be when the wave reaches it: the channel (max_channel_time 3s) plus the travel at speed 900
-- (datafeed hero 90), at most IlluminateRules.WAVE_PREDICT_SECS ahead (a marching wave meets his creeps or him and
-- stops). IlluminateRules.BestWaveAim scores both this spot and where it is now.
function X.CreepWavePoints(creeps, origin)
	local maxChannel = illuminateAbility:GetSpecialValueFloat("max_channel_time")
	local speed = math.max(1, illuminateAbility:GetSpecialValueInt("speed"))
	local units = {}
	for _, creep in pairs(creeps) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local now = creep:GetLocation()
			local delay =
				math.min(IlluminateRules.WAVE_PREDICT_SECS, maxChannel + GetUnitToLocationDistance(bot, now) / speed)
			units[#units + 1] = { now = now, later = creep:GetExtrapolatedLocation(delay), unit = creep }
		end
	end
	return units
end
-- A wave clear's aim through the most enemy lane creeps within 1200 (the wave reaches 1550), now and where they
-- will be: aim and the creeps it covers, or nil when fewer than minCount are covered.
function X.WaveClearAim(minCount, searchRange)
	searchRange = searchRange or IlluminateRules.WAVE_SEARCH_RANGE
	local creeps = bot:GetNearbyLaneCreeps(searchRange, true)
	if #creeps < minCount then
		return nil
	end
	local origin = bot:GetLocation()
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local units = X.CreepWavePoints(creeps, origin)
	local aim, covered, _, coveredNow = IlluminateRules.BestWaveAim(units, origin, length, radius)
	if aim == nil or covered < minCount or coveredNow < minCount then
		return nil
	end
	local inPath = {}
	for _, unit in ipairs(units) do
		if
			IlluminateRules.InWave(unit.now, origin, aim, length, radius)
			or IlluminateRules.InWave(unit.later, origin, aim, length, radius)
		then
			inPath[#inPath + 1] = unit.unit
		end
	end
	local aimPoint = Vector(aim.x, aim.y, origin.z)
	-- A far wave (a defend, past the usual search range) only with no visible enemy hero near him or the aim.
	if searchRange > IlluminateRules.WAVE_SEARCH_RANGE then
		if X.EnemyHeroNearWave(origin, aimPoint) then
			return nil
		end
	end
	return aimPoint, inPath
end
-- The enemy lane creeps in the wave's path from origin to aim (range 1550, radius 400, datafeed hero 90), for a
-- lane-harass cast's wave-clear switch (#378 game 335). 1600 is the nearby-unit query's limit.
function X.LaneCreepsInWave(origin, aim)
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local units = {}
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, true)) do
		if Fu.IsValid(creep) and IlluminateRules.InWave(creep:GetLocation(), origin, aim, length, radius) then
			units[#units + 1] = creep
		end
	end
	return units
end
-- A visible real enemy hero within IlluminateRules.DEFEND_WAVE_SAFE of Keeper or of the aim. Its own name (#378 game
-- 136): it was also called X.EnemyHeroNear, which replaced the no-argument X.EnemyHeroNear above, so every danger
-- check read "an enemy hero within 1600" (the distance to a nil aim reads 1000 in global_overrides.lua).
function X.EnemyHeroNearWave(origin, aim)
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemyHero) then
			if
				GetUnitToLocationDistance(enemyHero, origin) <= IlluminateRules.DEFEND_WAVE_SAFE
				or GetUnitToLocationDistance(enemyHero, aim) <= IlluminateRules.DEFEND_WAVE_SAFE
			then
				return true
			end
		end
	end
	return false
end
-- Early release (Illuminate End): desire, why (the cast's kind) and reason. kill / laning: the damage so far kills
-- the status target (a hero, a ranged creep in lane). wave: IlluminateRules.WaveReleaseWhy on the creeps the wave was aimed at. engage:
-- IlluminateRules.EngageReleaseWhy on the target (#378, game 122: only kill and laning ever released early, so a
-- wave clear always charged 3s and an engage wave charged on after its target walked out of the path). The damage so
-- far counts from the channel start (TrackIlluminate's castAt), not the order. X.lastRelease keeps the numbers for
-- the illuminate-end line.
function X.ConsiderIlluminateEnd()
	local status = bot.illuminate_status
	if status == nil or not Fu.CanCastAbility(illuminateEndAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local maxChannelTime = illuminateAbility:GetSpecialValueFloat("max_channel_time")
	local totalDamage = illuminateAbility:GetSpecialValueInt("total_damage")
	local state = bot._kotlIllum
	local startAt = state ~= nil and state.castAt or illuminateCastTime
	local elapsed = DotaTime() - startAt
	local currentDamage = IlluminateRules.DamageSoFar(elapsed, maxChannelTime, totalDamage)
	X.lastRelease = { secs = elapsed, dmg = currentDamage, kills = 0 }
	local kind = status[1]
	local reason = nil
	if kind == "kill" or kind == "laning" then
		local valid = kind == "kill" and Fu.IsValidHero(status[2]) or kind == "laning" and Fu.IsValid(status[2])
		if valid and Fu.CanKillTarget(status[2], currentDamage, DAMAGE_TYPE_MAGICAL) then
			reason = "kill"
			X.lastRelease.kills = 1
		end
	elseif (kind == "wave" or kind == "base-defend") and status.origin ~= nil and status.aim ~= nil then
		reason = X.WaveReleaseWhy(status, elapsed, maxChannelTime, currentDamage)
	elseif kind == "engage" and status.origin ~= nil and status.aim ~= nil then
		reason = X.EngageReleaseWhy(status, elapsed, maxChannelTime, currentDamage)
	elseif kind == "lane-harass" and status.origin ~= nil and status.aim ~= nil then
		-- Full channel while Keeper is safe (the damage grows with it; the wave only travels once released). Kill, or
		-- after 1s the target out of the path when a wave released now arrives (EngageReleaseWhy); a hit on Keeper or
		-- an enemy hero in reach releases in ChannelAbortWhy. With the cast's lane creeps still in the path when the
		-- target leaves, dies or vanishes, it turns into a wave clear (#378 game 335; maintainer 2026-12-30 for a dead
		-- or unseen target: "if the enemy hero walk back into the path then they will hit by illuminate"; the safety
		-- releases stay, status[1] is kept).
		local engageWhy = X.EngageReleaseWhy(status, elapsed, maxChannelTime, currentDamage)
		local waveWhy, creepsInPath = nil, 0
		if
			status.switched
			or (engageWhy == "leaving" or engageWhy == "gone") and status.units ~= nil and #status.units > 0
		then
			waveWhy, creepsInPath = X.WaveReleaseWhy(status, elapsed, maxChannelTime, currentDamage)
		end
		local switchNow
		reason, switchNow = IlluminateRules.LaneHarassReleaseWhy({
			elapsed = elapsed,
			maxChannel = maxChannelTime,
			engageWhy = engageWhy,
			switched = status.switched,
			creepsInPath = creepsInPath,
			waveWhy = waveWhy,
		})
		if switchNow then
			status.switched = true
			if state ~= nil then
				state.switched = true
			end
			-- reason= why the hero part ended (leaving, dead, unseen); release= the wave rule's answer at the switch.
			local target = status[2]
			local alive = target ~= nil and not target:IsNull() and target:IsAlive()
			X.LogKotl(
				string.format(
					"illuminate-switch from=lane-harass to=wave reason=%s creepsPath=%d secs=%.1f dmg=%d release=%s",
					tostring(IlluminateRules.SwitchCause(engageWhy, alive)),
					creepsInPath,
					elapsed,
					math.floor(currentDamage),
					tostring(reason)
				),
				"illuminate-switch",
				1
			)
		end
	end
	if reason ~= nil then
		return BOT_ACTION_DESIRE_HIGH, kind, reason
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end
-- The wave's numbers now: creeps of the cast in the path, killed by the damage so far, about to leave it (out of the
-- path when a wave released now reaches them), and not in it yet but walking in before a full release. Returns the
-- release why and the count in the path.
function X.WaveReleaseWhy(status, elapsed, maxChannelTime, currentDamage)
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local speed = math.max(1, illuminateAbility:GetSpecialValueInt("speed"))
	local origin, aim = status.origin, status.aim
	local inPath, kills, leaving, coming = 0, 0, 0, 0
	for _, creep in ipairs(status.units or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			local location = creep:GetLocation()
			local travel = GetUnitToLocationDistance(creep, origin) / speed
			if IlluminateRules.InWave(location, origin, aim, length, radius) then
				inPath = inPath + 1
				if Fu.CanKillTarget(creep, currentDamage, DAMAGE_TYPE_MAGICAL) then
					kills = kills + 1
				end
				if not IlluminateRules.InWave(creep:GetExtrapolatedLocation(travel), origin, aim, length, radius) then
					leaving = leaving + 1
				end
			elseif
				IlluminateRules.InWave(
					creep:GetExtrapolatedLocation(
						math.min(IlluminateRules.WAVE_PREDICT_SECS, math.max(0, maxChannelTime - elapsed) + travel)
					),
					origin,
					aim,
					length,
					radius
				)
			then
				coming = coming + 1
			end
		end
	end
	X.lastRelease.kills = kills
	-- A base-defend wave (heroes) keeps the engage's 1s floor except for kills (IlluminateRules.GroupReleaseWhy).
	local releaseRule = status[1] == "base-defend" and IlluminateRules.GroupReleaseWhy or IlluminateRules.WaveReleaseWhy
	local why = releaseRule({
		elapsed = elapsed,
		maxChannel = maxChannelTime,
		inPath = inPath,
		kills = kills,
		leavingSoon = leaving,
		coming = coming,
	})
	return why, inPath
end
-- The engage target now: killed by the damage so far, or where it will be when a wave released now reaches it
-- (0.3s to react plus the travel at speed 900), off the side of the path or past its end.
function X.EngageReleaseWhy(status, elapsed, maxChannelTime, currentDamage)
	local length = illuminateAbility:GetSpecialValueInt("range")
	local radius = illuminateAbility:GetSpecialValueInt("radius")
	local speed = math.max(1, illuminateAbility:GetSpecialValueInt("speed"))
	local origin, aim = status.origin, status.aim
	local target = status[2]
	local valid = Fu.IsValidHero(target) and target:CanBeSeen()
	local sideSoon, alongSoon = 0, 0
	local killable = false
	if valid then
		killable = Fu.CanKillTarget(target, currentDamage, DAMAGE_TYPE_MAGICAL)
		local soon = target:GetExtrapolatedLocation(0.3 + GetUnitToLocationDistance(target, origin) / speed)
		local waveEnd = IlluminateRules.WaveEnd(origin, aim, length)
		sideSoon = IlluminateRules.SegmentDistance(origin.x, origin.y, waveEnd.x, waveEnd.y, soon.x, soon.y)
		alongSoon = math.sqrt((soon.x - origin.x) ^ 2 + (soon.y - origin.y) ^ 2)
	end
	local why = IlluminateRules.EngageReleaseWhy({
		elapsed = elapsed,
		maxChannel = maxChannelTime,
		valid = valid,
		killable = killable,
		sideSoon = sideSoon,
		alongSoon = alongSoon,
		radius = radius,
		length = length,
	})
	if why == "kill" then
		X.lastRelease.kills = 1
	end
	return why
end
-- Illuminate End now, and [SHy-KOTL] illuminate-end why=<kind> reason= secs= dmg= kills= (both End paths).
function X.ReleaseIlluminate(why, reason, extra)
	local release = X.lastRelease or {}
	-- A lane harass that turned into a wave clear (#378 game 335) says so.
	if bot.illuminate_status ~= nil and bot.illuminate_status.switched then
		extra = (extra ~= nil and extra .. " " or "") .. "switched=wave"
	end
	X.LogKotl(
		string.format(
			"illuminate-end why=%s castWhy=%s reason=%s secs=%.1f dmg=%d kills=%d mode=%s%s",
			tostring(why),
			tostring(why),
			tostring(reason),
			release.secs or -1,
			math.floor(release.dmg or 0),
			release.kills or 0,
			X.ModeName(),
			extra ~= nil and " " .. extra or ""
		),
		"illuminate-end"
	)
	-- #378 game 130: a hit or danger release right at the cast means the cast rules missed what the release saw
	-- (IlluminateRules.CastSkipWhy). Should not appear.
	if (reason == "hit" or reason == "danger") and (release.secs or -1) >= 0 and release.secs < 0.1 then
		X.LogKotl(
			string.format(
				"illuminate-instant reason=%s castWhy=%s secs=%.2f mode=%s",
				tostring(reason),
				tostring(why),
				release.secs,
				X.ModeName()
			),
			"illuminate-instant"
		)
	end
	X.MarkIlluminateEarly()
	bot:Action_UseAbility(illuminateEndAbility)
end
function X.ConsiderBlindingLight()
	if not Fu.CanCastAbility(blindingLightAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, blindingLightAbility:GetCastRange())
	local castPoint = blindingLightAbility:GetCastPoint()
	local damage = blindingLightAbility:GetSpecialValueInt("damage")
	local radius = blindingLightAbility:GetSpecialValueInt("radius")
	local abilityLevel = blindingLightAbility:GetLevel()
	for _, enemyHero in pairs(nearbyEnemies) do
		-- Range check added: nearbyEnemies reaches 1600, so a killable enemy 1600 away made Keeper walk up to it.
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
		then
			if
				Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
				and not enemyHero:HasModifier("modifier_troll_warlord_battle_trance")
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation(), "kill"
			end
			if
				enemyHero:HasModifier("modifier_troll_warlord_battle_trance") and Fu.IsAttacking(enemyHero)
				or enemyHero:HasModifier("modifier_legion_commander_duel") and Fu.GetHP(enemyHero) > 0.25
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation(), "stop-buff"
			end
		end
	end
	-- Fight-blind (#378): 2+ attacking enemy heroes in one radius, or an enemy core hitting our hero, in a fight his
	-- team takes. Blinding Light (Valve datafeed hero_id=90): miss 45% for 4s, radius 425/450/475/500 (read above),
	-- knockback 175 to the edge, damage 90/140/190/240, cast range 500/575/650/725, cooldown 24/21/18/15.
	local fightBlindLocation = X.FightBlindAim(castRange, radius)
	if fightBlindLocation ~= nil then
		return BOT_ACTION_DESIRE_HIGH, fightBlindLocation, "fight-blind"
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not botTarget:HasModifier("modifier_enigma_black_hole_pull")
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not botTarget:HasModifier("modifier_legion_commander_duel")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			if Fu.IsChasingTarget(bot, botTarget) then
				local castLocation = Fu.VectorAway(botTarget:GetLocation(), bot:GetLocation(), castRange * 0.5)
				return BOT_ACTION_DESIRE_HIGH, castLocation, "chase"
			end
		end
	end
	if
		Fu.IsRetreating(bot)
		and not Fu.IsRealInvisible(bot)
		and not Fu.CanCastAbility(solarBindAbility)
		and bot:WasRecentlyDamagedByAnyHero(3.0)
	then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsInRange(bot, enemyHero, radius)
				and Fu.IsChasingTarget(enemyHero, bot)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsDisabled(enemyHero)
			then
				return BOT_ACTION_DESIRE_HIGH, (bot:GetLocation() + enemyHero:GetLocation()) / 2, "retreat"
			end
		end
	end
	for _, allyHero in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsInRange(bot, allyHero, castRange)
			and Fu.IsRetreating(allyHero)
			and not allyHero:IsIllusion()
		then
			local allyNearbyEnemies = allyHero:GetNearbyHeroes(radius, true, BOT_MODE_NONE)
			if
				Fu.IsValidHero(allyNearbyEnemies[1])
				and Fu.CanCastOnNonMagicImmune(allyNearbyEnemies[1])
				and not Fu.IsSuspiciousIllusion(allyNearbyEnemies[1])
				and not allyNearbyEnemies[1]:HasModifier("modifier_enigma_black_hole_pull")
				and not allyNearbyEnemies[1]:HasModifier("modifier_faceless_void_chronosphere_freeze")
				and not allyNearbyEnemies[1]:HasModifier("modifier_legion_commander_duel")
				and not allyNearbyEnemies[1]:HasModifier("modifier_necrolyte_reapers_scythe")
			then
				-- Blinding Light knocks units to the edge of the area (datafeed), i.e. away from its centre.
				-- The centre used to be past the enemy (VectorAway), which knocked the chaser onto the
				-- retreating ally. Put the centre between them so the chaser is knocked away from the ally.
				local castLocation =
					Fu.VectorTowards(allyNearbyEnemies[1]:GetLocation(), allyHero:GetLocation(), radius * 0.4)
				X.LogKotl(
					"blind-save ally=" .. allyHero:GetUnitName() .. " enemy=" .. allyNearbyEnemies[1]:GetUnitName()
				)
				return BOT_ACTION_DESIRE_HIGH, castLocation, "save"
			end
		end
	end
	if abilityLevel >= 3 and (Fu.IsPushing(bot) or Fu.IsDefending(bot)) then
		local laneCreeps = bot:GetNearbyLaneCreeps(castRange, true)
		if #laneCreeps >= 4 then
			local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, 0, 0)
			if aoeLocation.count >= 4 then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "wave"
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderChakraMagic()
	if not Fu.CanCastAbility(chakraMagicAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, chakraMagicAbility:GetCastRange())
	local manaRestore = chakraMagicAbility:GetSpecialValueInt("mana_restore")
	local selfBonusPct = chakraMagicAbility:GetSpecialValueInt("self_bonus")
	local own = {
		unit = bot,
		missing = bot:GetMaxMana() - bot:GetMana(),
		ratio = bot:GetMana() / math.max(1, bot:GetMaxMana()),
		-- Illuminate and Blinding Light are the basic spells he keeps on cooldown; 2s left is worth cutting.
		spellOnCooldown = illuminateAbility:GetCooldownTimeRemaining() >= 2
			or blindingLightAbility:GetCooldownTimeRemaining() >= 2,
	}
	local allies = {}
	for _, allyHero in pairs(Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)) do
		if Fu.IsValidHero(allyHero) and allyHero ~= bot and not allyHero:IsIllusion() and allyHero:GetMaxMana() > 0 then
			allies[#allies + 1] = {
				unit = allyHero,
				missing = allyHero:GetMaxMana() - allyHero:GetMana(),
				ratio = allyHero:GetMana() / allyHero:GetMaxMana(),
			}
		end
	end
	local target, why = X.ChakraMagicChoice(own, allies, manaRestore, selfBonusPct)
	if target ~= nil then
		return BOT_ACTION_DESIRE_HIGH, target, why
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- Who gets Chakra Magic, and why. 7.42 game files (npc_dota_hero_keeper_of_the_light.txt): it restores
-- mana_restore (105-300, self_bonus 30% more on himself), takes cooldown_reduction (2.5-5.5s) off the target's
-- basic abilities that are on cooldown, costs no mana and has a 20-11s cooldown, so it is worth casting about
-- every time it is ready.
--   ally-low: an ally under half mana who can take the whole restore, the lowest first (unless Keeper is
--     under 30% and lower than that ally);
--   after-spell: himself right after Illuminate or Blinding Light, when half of the restore is not wasted;
--   self-mana: himself when he misses 1.2x the restore (the old rule);
--   ally-top-up: an ally missing 1.3x the restore (the old rule), the emptiest first.
-- own: { unit, missing, ratio, spellOnCooldown }; allies: list of { unit, missing, ratio }.
function X.ChakraMagicChoice(own, allies, manaRestore, selfBonusPct)
	local lowAlly = nil
	for _, ally in ipairs(allies) do
		if ally.ratio < 0.5 and ally.missing >= manaRestore and (lowAlly == nil or ally.ratio < lowAlly.ratio) then
			lowAlly = ally
		end
	end
	if lowAlly ~= nil and (own.ratio >= 0.3 or own.ratio >= lowAlly.ratio) then
		return lowAlly.unit, "ally-low"
	end
	local selfRestore = manaRestore * (1 + selfBonusPct / 100)
	if own.spellOnCooldown and own.missing >= selfRestore * 0.5 then
		return own.unit, "after-spell"
	end
	if own.missing > manaRestore * 1.2 then
		return own.unit, "self-mana"
	end
	local topUpAlly = nil
	for _, ally in ipairs(allies) do
		if ally.missing > manaRestore * 1.3 and (topUpAlly == nil or ally.missing > topUpAlly.missing) then
			topUpAlly = ally
		end
	end
	if topUpAlly ~= nil then
		return topUpAlly.unit, "ally-top-up"
	end
	return nil, nil
end
function X.ConsiderSolarBind()
	if not Fu.CanCastAbility(solarBindAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, solarBindAbility:GetCastRange())
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:HasModifier("modifier_dazzle_shallow_grave")
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_keeper_of_the_light_radiant_bind")
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if
		Fu.IsRetreating(bot)
		and not Fu.IsRealInvisible(bot)
		and not Fu.CanCastAbility(blindingLightAbility)
		and bot:WasRecentlyDamagedByAnyHero(3.0)
	then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsInRange(bot, enemyHero, 400)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsDisabled(enemyHero)
				and not enemyHero:HasModifier("modifier_keeper_of_the_light_radiant_bind")
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
		end
	end
	if not Fu.CanCastAbility(blindingLightAbility) then
		for _, allyHero in pairs(nearbyAllies) do
			if
				Fu.IsValidHero(allyHero)
				and Fu.IsInRange(bot, allyHero, castRange)
				and Fu.IsRetreating(allyHero)
				and not allyHero:IsIllusion()
			then
				local allyNearbyEnemies = allyHero:GetNearbyHeroes(400, true, BOT_MODE_NONE)
				if
					Fu.IsValidHero(allyNearbyEnemies[1])
					and Fu.CanCastOnNonMagicImmune(allyNearbyEnemies[1])
					and Fu.CanCastOnTargetAdvanced(allyNearbyEnemies[1])
					and not Fu.IsSuspiciousIllusion(allyNearbyEnemies[1])
					and not Fu.IsDisabled(allyNearbyEnemies[1])
					and not allyNearbyEnemies[1]:HasModifier("modifier_necrolyte_reapers_scythe")
					and not allyNearbyEnemies[1]:HasModifier("modifier_keeper_of_the_light_radiant_bind")
				then
					return BOT_ACTION_DESIRE_HIGH, allyNearbyEnemies[1]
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
			and not Fu.IsSpellBlockUp(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, castRange) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderWillOWisp()
	if not Fu.CanCastAbility(willOWispAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, willOWispAbility:GetCastRange())
	local radius = willOWispAbility:GetSpecialValueInt("radius")
	local castPoint = willOWispAbility:GetCastPoint()
	-- Will-O-Wisp has no "duration" key (game KV), so the old "duration > 0.5" test read 0 and the
	-- TP-cancel branch never fired. Its first pull comes after off_duration_initial (1.0s).
	local firstPullDelay = willOWispAbility:GetSpecialValueFloat("off_duration_initial")
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and enemyHero:HasModifier("modifier_teleporting")
		then
			local teleportTimeLeft = Fu.GetModifierTime(enemyHero, "modifier_teleporting")
			if teleportTimeLeft > castPoint + firstPullDelay then
				X.LogKotl("wisp-tp target=" .. enemyHero:GetUnitName())
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
			end
		end
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		if #enemiesInRadius >= 2 and (Fu.IsCore(enemiesInRadius[1]) or Fu.IsCore(enemiesInRadius[2])) then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- Spirit Form (#378, game 122: never cast in 22 minutes; the only rule wanted a target within 1200 and a won fight).
-- Datafeed hero 90 (7.42): duration 40/45/50s, cooldown 85/80/75, mana 75/125/175, +100/150/200 cast range, and a
-- separate spirit channels Illuminate (Keeper moves and casts freely; the wave heals allies 60). So it goes on at
-- the start of any fight, defend or push with 2+ enemy heroes near, and for a push / defend wave clear when mana
-- allows (IlluminateRules.SpiritFormWhy). Mana for one Illuminate is kept.
function X.ConsiderSpiritForm()
	if not Fu.CanCastAbility(spiritFormAbility) then
		return BOT_ACTION_DESIRE_NONE
	end
	local enemies = 0
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.IsInRange(bot, enemyHero, IlluminateRules.SPIRIT_FIGHT_RANGE)
		then
			enemies = enemies + 1
		end
	end
	local mode = bot:GetActiveMode()
	local pushDefend = Fu.IsPushing(bot) or Fu.IsDefending(bot)
	local fight = isGoingOnSomeone or pushDefend or mode == BOT_MODE_ATTACK or Fu.IsInTeamFight(bot, 1200)
	local laneCreeps = 0
	if pushDefend then
		laneCreeps = #bot:GetNearbyLaneCreeps(1200, true)
	end
	local spiritWhy = IlluminateRules.SpiritFormWhy({
		enemies = enemies,
		fight = fight,
		pushDefend = pushDefend,
		laneCreeps = laneCreeps,
		mana = bot:GetMana(),
		maxMana = bot:GetMaxMana(),
		spiritCost = spiritFormAbility:GetManaCost(),
		illuminateCost = illuminateAbility:IsTrained() and illuminateAbility:GetManaCost() or 0,
	})
	if spiritWhy ~= nil then
		X.LogSpiritForm(spiritWhy, enemies)
		return BOT_ACTION_DESIRE_HIGH
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, 1200)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_troll_warlord_battle_trance")
			and not botTarget:HasModifier("modifier_ursa_enrage")
		then
			if
				Fu.WeAreStronger(bot, 1600)
				or bot:GetEstimatedDamageToTarget(true, botTarget, 10.0, DAMAGE_TYPE_ALL) > botTarget:GetHealth()
			then
				X.LogSpiritForm("kill", enemies)
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
return X
