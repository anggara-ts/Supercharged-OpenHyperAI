-- Dark Willow: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local InterruptRules = require(GetScriptDirectory() .. "/lib/systems/interrupt_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } }
local tAllAbilityBuildList = { { 1, 2, 2, 3, 2, 4, 2, 1, 1, 1, 4, 3, 3, 3, 4 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 35,789 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_cyclone",
	"item_blink",
	"item_aghanims_shard",
	"item_essence_distiller",
	"item_moon_shard",
	"item_aeon_disk",
	"item_sheepstick",
	"item_wind_waker",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 35,301 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_tranquil_boots",
	"item_cyclone",
	"item_blink",
	"item_aghanims_shard",
	"item_essence_distiller",
	"item_moon_shard",
	"item_aeon_disk",
	"item_sheepstick",
	"item_wind_waker",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3 has 998 matches, built from pos 2 (3,677) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_ultimate_scepter",
	"item_witch_blade",
	"item_moon_shard",
	"item_travel_boots",
	"item_devastator",
	"item_ultimate_scepter_2",
	"item_orchid",
	"item_hurricane_pike",
	"item_maelstrom",
	"item_mjollnir",
	"item_aghanims_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1 has 519 matches, built from pos 2 (3,677) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_ultimate_scepter",
	"item_witch_blade",
	"item_moon_shard",
	"item_travel_boots",
	"item_devastator",
	"item_ultimate_scepter_2",
	"item_orchid",
	"item_hurricane_pike",
	"item_maelstrom",
	"item_mjollnir",
	"item_aghanims_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 3,677 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_ultimate_scepter",
	"item_witch_blade",
	"item_moon_shard",
	"item_travel_boots",
	"item_devastator",
	"item_ultimate_scepter_2",
	"item_orchid",
	"item_hurricane_pike",
	"item_maelstrom",
	"item_mjollnir",
	"item_aghanims_shard",
	"item_travel_boots_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_ultimate_scepter", "item_magic_wand" }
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
local ShadowRealmRules = require(GetScriptDirectory() .. "/lib/systems/shadow_realm_rules")
local EnemySpells = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
local BrambleRules = require(GetScriptDirectory() .. "/lib/systems/bramble_rules")
local brambleMazeAbility =
	SafeAbility(bot:GetAbilityByName("dark_willow_bramble_maze"), "dark_willow_bramble_maze", "dark_willow")
local shadowRealmAbility =
	SafeAbility(bot:GetAbilityByName("dark_willow_shadow_realm"), "dark_willow_shadow_realm", "dark_willow")
local cursedCrownAbility =
	SafeAbility(bot:GetAbilityByName("dark_willow_cursed_crown"), "dark_willow_cursed_crown", "dark_willow")
local bedlamAbility = SafeAbility(bot:GetAbilityByName("dark_willow_bedlam"), "dark_willow_bedlam", "dark_willow")
local terrorizeAbility =
	SafeAbility(bot:GetAbilityByName("dark_willow_terrorize"), "dark_willow_terrorize", "dark_willow")
local brambleMazeDesire, brambleMazeLocation
local shadowRealmDesire
local cursedCrownDesire, cursedCrownTarget
local bedlamDesire
local terrorizeDesire, terrorizeLocation
local lastBedlamTime = 0
local lastTerrorizeTime = 0
local botTarget
local isGoingOnSomeone
local isRetreating
local hpRatio
local isInTeamFight
-- Shadow Realm hold (#48): runs inside the realm, even when the item think counts her as invulnerable
-- (bThinkWhileInvulnerable lets only this tick run then).
X["bThinkWhileInvulnerable"] = true
function X.SkillsComplement()
	X.TrackEnemyJumps()
	X.SampleOwnHp()
	local okRealm, realmOrder = pcall(X.ShadowRealmTick)
	if not okRealm then
		X.LogRealmError(realmOrder)
	end
	if okRealm and realmOrder or bot:IsInvulnerable() then
		return
	end
	-- Before Fu.CanNotUseAbility below: it acts while she channels a TP or uses an ability (#203, game 101 t=1660 a
	-- retreat stall with using=true under Roshan).
	if X.ConsiderDangerRealm() then
		return
	end
	local context = AbilityContext.Build(bot)
	isGoingOnSomeone = context.isEngaging
	isRetreating = context.isRetreating
	hpRatio = context.hp
	isInTeamFight = context.isTeamFight
	X.TrackEnemyTeleports()
	if Fu.CanNotUseAbility(bot) then
		return
	end
	-- Cornered realm first (#203, game 083 47:06): Bramble Maze, Terrorize and Bedlam each return, and the silence
	-- or stun of the gank lands within a second.
	local cornerTrigger, cornerInfo = X.ConsiderCorneredRealm()
	if cornerTrigger ~= nil then
		X.StartShadowRealm("retreat", nil, "cornered")
		X.LogCorneredRealm(cornerTrigger, cornerInfo)
		bot:Action_UseAbility(shadowRealmAbility)
		return
	end
	brambleMazeDesire, brambleMazeLocation = X.ConsiderBrambleMaze()
	if brambleMazeDesire > 0 and X.BrambleAllowed(brambleMazeLocation) then
		bot:Action_UseAbilityOnLocation(brambleMazeAbility, brambleMazeLocation)
		return
	end
	-- Terrorize is considered before Bedlam: casting one puts the other on cooldown (shared levels
	-- and cooldown), and Bedlam fired on any enemy near Dark Willow in a fight, so the fear was
	-- almost never cast.
	terrorizeDesire, terrorizeLocation = X.ConsiderTerrorize()
	if terrorizeDesire > 0 then
		bot:Action_UseAbilityOnLocation(terrorizeAbility, terrorizeLocation)
		lastTerrorizeTime = DotaTime()
		return
	end
	bedlamDesire = X.ConsiderBedlam()
	if bedlamDesire > 0 then
		bot:Action_UseAbility(bedlamAbility)
		lastBedlamTime = DotaTime()
		return
	end
	local shadowRealmWhy, shadowRealmTarget, shadowRealmRule
	shadowRealmDesire, shadowRealmWhy, shadowRealmTarget, shadowRealmRule = X.ConsiderShadowRealm()
	if shadowRealmDesire > 0 then
		X.StartShadowRealm(shadowRealmWhy, shadowRealmTarget, shadowRealmRule)
		bot:Action_UseAbility(shadowRealmAbility)
		-- return: without it the Cursed Crown order below replaced Shadow Realm in the same frame.
		return
	end
	cursedCrownDesire, cursedCrownTarget = X.ConsiderCurseCrown()
	if cursedCrownDesire > 0 then
		bot:Action_UseAbilityOnEntity(cursedCrownAbility, cursedCrownTarget)
		return
	end
end
-- Interrupt probes (#48): after an interrupt cast, look at the target once the effect should have landed and log
-- whether the teleport/channel stopped. [SHy-DARK_WILLOW] interrupt-result spell= target= seen= moved= rooted=
-- feared= tp= channel=. tp=false alone is ambiguous (a finished TP reads false too): moved= is the distance from
-- where the target stood at the cast (a completed TP moves it far), seen=false means it is out of vision.
local interruptProbes = {}
function X.StartInterruptProbe(spell, target, delay)
	interruptProbes[spell] = {
		target = target,
		name = target:GetUnitName(),
		from = target:GetLocation(),
		checkAt = DotaTime() + delay,
	}
end
function X.CheckInterruptProbes()
	for spell, probe in pairs(interruptProbes) do
		if DotaTime() >= probe.checkAt then
			interruptProbes[spell] = nil
			local target = probe.target
			local seen = target ~= nil and not target:IsNull() and target:IsAlive() and target:CanBeSeen()
			local moved, rooted, feared, tp, channel = -1, "-", "-", "-", "-"
			if seen then
				moved = Fu.GetLocationToLocationDistance(probe.from, target:GetLocation())
				rooted = tostring(target:HasModifier("modifier_dark_willow_bramble_maze"))
				feared = tostring(target:HasModifier("modifier_dark_willow_debuff_fear"))
				tp = tostring(target:HasModifier("modifier_teleporting"))
				channel = tostring(target:IsChanneling())
			end
			pcall(
				print,
				string.format(
					"[SHy-DARK_WILLOW] t=%.0f interrupt-result spell=%s target=%s seen=%s moved=%d rooted=%s feared=%s tp=%s channel=%s",
					DotaTime(),
					spell,
					probe.name,
					tostring(seen),
					math.floor(moved),
					rooted,
					feared,
					tp,
					channel
				)
			)
		end
	end
end
-- Time left of an enemy's TP (InterruptRules.TrackTeleport): the modifier read, checked once per TP against the
-- clock. [SHy-DARK_WILLOW] tp-left target= first= second= dt= real=yes|no, once per TP. TP channel 3.0, or 2.0
-- with Boots of Travel 2 (7.42 items.txt: item_tpscroll AbilityChannelTime 3.0, item_travel_boots_2 tp_channel_time 2).
local teleportMemory = {}
function X.TeleportLeft(enemy)
	local modLeft = Fu.GetModifierTime(enemy, "modifier_teleporting")
	local channelTime = 3.0
	local ok, hasBoots2 = pcall(Fu.HasItem, enemy, "item_travel_boots_2")
	if ok and hasBoots2 then
		channelTime = 2.0
	end
	local left, entry, decided =
		InterruptRules.TrackTeleport(teleportMemory, enemy:GetUnitName(), modLeft, DotaTime(), channelTime)
	if decided then
		local real = "no"
		if entry.real then
			real = "yes"
		end
		pcall(
			print,
			string.format(
				"[SHy-DARK_WILLOW] t=%.0f tp-left target=%s first=%.2f second=%.2f dt=%.2f real=%s channel=%.1f",
				DotaTime(),
				enemy:GetUnitName(),
				entry.firstLeft,
				entry.secondLeft,
				entry.dt,
				real,
				channelTime
			)
		)
	end
	return left
end
-- Every think: follow the TPs of enemy heroes near her, so the first read is taken when the TP starts, not when
-- one of her spells comes off cooldown.
function X.TrackEnemyTeleports()
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)) do
		if Fu.IsValidHero(enemy) and enemy:HasModifier("modifier_teleporting") then
			X.TeleportLeft(enemy)
		end
	end
end
-- Time left of an enemy's channel: the TP modifier's remaining time, else the channelled ability's channel time
-- counted from the first think this bot saw it (an upper bound if she saw it late). src: tp|channel|unknown.
-- Third value: the enemy's active ability name ("-" when the API gives none), for the log (#48, game 065: the
-- t=3155 interrupt on Primal Beast said src=channel but not which channel).
local channelMemory = {}
function X.EnemyChannelLeft(enemy)
	local active = enemy:GetCurrentActiveAbility()
	local name = "-"
	if active ~= nil and not active:IsNull() then
		name = active:GetName() or "-"
	end
	if enemy:HasModifier("modifier_teleporting") then
		return X.TeleportLeft(enemy), "tp", name ~= "-" and name or "item_tpscroll"
	end
	if active == nil or active:IsNull() then
		return 0, "unknown", name
	end
	local channelTime = active:GetChannelTime() or 0
	if channelTime <= 0 then
		return 0, "unknown", name
	end
	return InterruptRules.TrackChannel(channelMemory, enemy:GetUnitName(), name, channelTime, DotaTime()),
		"channel",
		name
end
-- A channel or cast phase a root cancels (InterruptRules.ROOT_CANCELS, from the game files): time left, the
-- ability name and src tp|channel|cast; src "none" when the enemy is doing nothing a root cancels.
function X.EnemyRootCancelLeft(enemy)
	local active = enemy:GetCurrentActiveAbility()
	local name = nil
	if active ~= nil and not active:IsNull() then
		name = active:GetName()
	end
	if enemy:HasModifier("modifier_teleporting") then
		return X.TeleportLeft(enemy), name or "item_tpscroll", "tp"
	end
	local entry = name ~= nil and InterruptRules.ROOT_CANCELS[name] or nil
	if entry == nil then
		return 0, name, "none"
	end
	local total = 0
	if entry.kind == "channel" and enemy:IsChanneling() then
		total = active:GetChannelTime() or 0
	elseif entry.kind == "cast" and active:IsInAbilityPhase() then
		total = active:GetCastPoint() or 0
	end
	if total <= 0 then
		return 0, name, "none"
	end
	return InterruptRules.TrackChannel(channelMemory, enemy:GetUnitName(), name, total, DotaTime()), name, entry.kind
end
-- [SHy-DARK_WILLOW] bramble why=... lines, each why at most once per 3s.
local brambleLogAt = {}
function X.LogBramble(why, fmt, ...)
	if DotaTime() < (brambleLogAt[why] or -999) then
		return
	end
	brambleLogAt[why] = DotaTime() + 3
	pcall(print, string.format("[SHy-DARK_WILLOW] t=%.0f " .. fmt, DotaTime(), ...))
end
-- Bramble Maze (#48, maintainer 2026-11-21: "team fight, engaging, cancelling channeling (that can be cancelled
-- with roots)"). Datafeed (hero 119): cast range 1000-1300, cast point 0.3, 8 brambles in a 500 area that grow
-- after 0.3s; an enemy within 90 of one is rooted 1-2.5s; "Does not interrupt channeling spells upon rooting".
-- Single targets: cast so the first (east) inner bramble grows on the hero (InterruptRules.BrambleAim), an
-- instant root 0.7s after the order. Fights: the zone over the most enemies that are free to move.
function X.ConsiderBrambleMaze()
	X.CheckInterruptProbes()
	if not brambleMazeAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = brambleMazeAbility:GetCastRange()
	local castPoint = brambleMazeAbility:GetCastPoint()
	local growDelay = brambleMazeAbility:GetSpecialValueFloat("initial_creation_delay")
	local latchDelay = brambleMazeAbility:GetSpecialValueFloat("latch_creation_delay")
	local interval = brambleMazeAbility:GetSpecialValueFloat("latch_creation_interval")
	local zoneRadius = brambleMazeAbility:GetSpecialValueInt("placement_range")
	if zoneRadius <= 0 then
		zoneRadius = 500
	end
	local botLocation = bot:GetLocation()
	-- Where to cast so a bramble grows on `location`; nil when no cardinal spot is in range.
	local function Aim(location)
		local x, y, aim, index =
			InterruptRules.BrambleAim(location.x, location.y, botLocation.x, botLocation.y, castRange)
		if x == nil then
			return nil
		end
		return Vector(x, y, location.z),
			aim,
			InterruptRules.BrambleRootTime(castPoint, growDelay, latchDelay, interval, index)
	end
	-- An inner bramble sits 200 from the cast point, so a target up to 200 past cast range can still be aimed at.
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange + 200, true, BOT_MODE_NONE)
	botTarget = Fu.GetProperTarget(bot)
	-- Cancel what a root cancels, if the root lands first (cast point + grow + latch delay + spawn order).
	for _, enemy in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemy)
			and (enemy:IsChanneling() or enemy:IsCastingAbility() or enemy:HasModifier("modifier_teleporting"))
			and Fu.CanCastOnNonMagicImmune(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and not enemy:IsRooted()
		then
			local left, channel, src = X.EnemyRootCancelLeft(enemy)
			if src ~= "none" then
				local location, aim, arrive = Aim(enemy:GetLocation())
				if location ~= nil then
					if InterruptRules.LandsBeforeChannelEnds(arrive, left) then
						X.LogBramble(
							"interrupt",
							"bramble why=interrupt target=%s channel=%s aim=%s arrive=%.2f left=%.2f margin=%.2f src=%s",
							enemy:GetUnitName(),
							channel,
							aim,
							arrive,
							left,
							left - arrive,
							src
						)
						X.StartInterruptProbe("bramble", enemy, arrive + 0.5)
						return BOT_ACTION_DESIRE_HIGH, location
					end
					X.LogBramble(
						"too-late",
						"bramble-skip why=too-late target=%s channel=%s arrive=%.2f left=%.2f margin=%.2f src=%s",
						enemy:GetUnitName(),
						channel,
						arrive,
						left,
						left - arrive,
						src
					)
				end
			end
		end
	end
	-- Team fight: the zone where it catches the most enemy heroes that are free to move (predicted to where they
	-- will be when the brambles grow), 2 or more.
	if not isRetreating and (isInTeamFight or #nearbyEnemies >= 2) then
		local aoe = bot:FindAoELocation(true, true, botLocation, castRange, zoneRadius, castPoint + growDelay, 0)
		if aoe ~= nil and aoe.count ~= nil and aoe.count >= 2 then
			local free = 0
			for _, enemy in pairs(Fu.GetEnemiesNearLoc(aoe.targetloc, zoneRadius)) do
				if
					Fu.IsValidHero(enemy)
					and not Fu.IsSuspiciousIllusion(enemy)
					and Fu.CanCastOnNonMagicImmune(enemy)
					and not Fu.IsDisabled(enemy)
					and not enemy:IsRooted()
				then
					free = free + 1
				end
			end
			if free >= 2 then
				X.LogBramble("teamfight", "bramble why=teamfight n=%d aim=zone", free)
				return BOT_ACTION_DESIRE_HIGH, aoe.targetloc
			end
		end
	end
	-- Engage: put the first bramble where the target will stand when it grows (still targets: where it is).
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange + 200)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:IsRooted()
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			local lead = InterruptRules.BrambleRootTime(castPoint, growDelay, latchDelay, 0, 0)
			local predicted = botTarget:GetLocation()
			if Fu.IsMoving(botTarget) then
				predicted = botTarget:GetExtrapolatedLocation(lead)
			end
			local location, aim = Aim(predicted)
			if location ~= nil then
				X.LogBramble(
					"engage",
					"bramble why=engage target=%s lead=%.2f aim=%s moving=%s",
					botTarget:GetUnitName(),
					lead,
					aim,
					tostring(Fu.IsMoving(botTarget))
				)
				return BOT_ACTION_DESIRE_HIGH, location
			end
		end
	end
	if
		isRetreating
		and Fu.IsValid(nearbyEnemies[1])
		and Fu.IsInRange(bot, nearbyEnemies[1], castRange)
		and Fu.CanCastOnNonMagicImmune(nearbyEnemies[1])
		and not Fu.IsDisabled(nearbyEnemies[1])
		and not Fu.IsRealInvisible(bot)
		and not Fu.IsSuspiciousIllusion(nearbyEnemies[1])
	then
		X.LogBramble("retreat", "bramble why=retreat target=%s aim=zone", nearbyEnemies[1]:GetUnitName())
		return BOT_ACTION_DESIRE_HIGH, nearbyEnemies[1]:GetLocation()
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderShadowRealm()
	if not shadowRealmAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	local attackRangeBonus = shadowRealmAbility:GetSpecialValueInt("attack_range_bonus")
	if attackRangeBonus <= 0 then
		attackRangeBonus = 600
	end
	local attackRange = bot:GetAttackRange()
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, attackRange + attackRangeBonus, true, BOT_MODE_NONE)
	botTarget = Fu.GetProperTarget(bot)
	if isGoingOnSomeone then
		-- Dodge: hurt in a fight against 2+ (the old rule, kept). The hit after it still ends the realm.
		if
			hpRatio < 0.5
			and Fu.IsValidHero(botTarget)
			and Fu.CanCastOnMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, bot:GetAttackRange())
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_abaddon_borrowed_time")
			and not Fu.IsRealInvisible(bot)
			and nearbyEnemies ~= nil
			and #nearbyEnemies >= 2
		then
			return BOT_ACTION_DESIRE_HIGH, "dodge", botTarget
		end
		-- Attack (#48, maintainer game 067 4:50): go on the target within attack range + 600, hold the hit up to 3s
		-- for the full bonus (X.ShadowRealmTick). Only in the attack mode, the one whose attack order the hold
		-- replaces (override_generic/mode_attack_generic.lua); another mode's attack would end the realm at once.
		-- The bonus is magic damage: not on a magic-immune target. Mana for Cursed Crown stays.
		local crownCost = cursedCrownAbility:IsTrained() and cursedCrownAbility:GetManaCost() or 0
		if
			bot:GetActiveMode() == BOT_MODE_ATTACK
			and Fu.IsValidHero(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not botTarget:IsAttackImmune()
			and not botTarget:HasModifier("modifier_abaddon_borrowed_time")
			and not botTarget:HasModifier("modifier_dazzle_shallow_grave")
			and GetUnitToUnitDistance(bot, botTarget) <= attackRange + attackRangeBonus
			and not Fu.IsRealInvisible(bot)
			and bot:GetMana() - shadowRealmAbility:GetManaCost() >= crownCost
			and botTarget:GetHealth()
				> botTarget:GetActualIncomingDamage(bot:GetAttackDamage() * 2, DAMAGE_TYPE_PHYSICAL)
		then
			-- Not in a losing fight (#48, game 069): under 60% HP or outnumbered within 1200.
			local enemies, ourHeroes = X.FightCounts()
			local skip = ShadowRealmRules.AttackSkip(hpRatio, enemies, ourHeroes)
			if skip == nil then
				return BOT_ACTION_DESIRE_HIGH, "attack", botTarget, "attack"
			end
			X.LogRealmSkip("attack", skip, enemies, ourHeroes)
		end
	end
	if not Fu.IsRealInvisible(bot) and nearbyEnemies ~= nil and #nearbyEnemies >= 1 then
		local rule, skip = ShadowRealmRules.Escape({
			retreating = isRetreating,
			engaging = isGoingOnSomeone,
			hp = hpRatio,
			hit = bot:WasRecentlyDamagedByAnyHero(2),
		})
		if rule ~= nil then
			if Fu.DidEnemyCastAbility() or hpRatio < 0.5 or Fu.IsStunProjectileIncoming(bot, 800) then
				return BOT_ACTION_DESIRE_HIGH, "retreat", nil, rule
			end
			return BOT_ACTION_DESIRE_MODERATE, "retreat", nil, rule
		end
		if skip ~= nil then
			local enemies, ourHeroes = X.FightCounts()
			X.LogRealmSkip("retreat", skip, enemies, ourHeroes)
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Every think: the distance of each real enemy hero within 1600, for the jump-in trigger (ShadowRealmRules.Jump: an
-- enemy within 450 that was 500+ farther 0.6s ago, or not seen in that time). A jump is kept in bot._dwJump.
-- Keyed by the unit handle (weak keys, like channel_save.lua), not the name: two units of one name (Meepo, a Tempest
-- Double, an illusion IsSuspiciousIllusion misses) would read each other's distance as a jump.
local enemySeen = setmetatable({}, { __mode = "k" })
-- A unit handle does not carry a sighting across the fog (an enemy hero's handle can read IsNull out of vision,
-- docs/BOT_API_RUNTIME.md "Enemy hero handles"; game 087 t=1108 kind=appear from=-1). So an "appear" is checked
-- against his player's last-seen spot (GetHeroLastSeenInfo, team vision), sampled every LAST_SEEN_EVERY before the
-- sighting: player ID -> { loc, ago (time_since_seen then), at (DotaTime of the sample), anchor and since (the spot
-- he was first seen at within LANDING_RADIUS, and when), prev (the last sighting before he reached that spot: loc,
-- ago, at) }. Two sightings, because the newest can already be his landing spot (ShadowRealmRules.AppearIsJump).
local enemyLastSeen = {}
local LAST_SEEN_EVERY = 0.2
-- Jump items and spells for ShadowRealmRules.AppearIsJump: a hero that has one can land next to her out of the fog.
-- A judgement list (spells that move the caster to a spot or a unit at once or nearly: blinks, leaps, dashes, rolls,
-- the Teleportation TP); the ability names are the ones our hero files cast (bots/heroes/hero_<name>.lua). Whether an
-- enemy's item slots read is unsettled (docs/BOT_API_RUNTIME.md: enemy items read nothing in game 068), so the
-- jump-skip and realm-cornered lines print jumper= for a game to show it.
local JUMP_ITEMS = {
	"item_blink",
	"item_overwhelming_blink",
	"item_swift_blink",
	"item_arcane_blink",
	"item_force_staff",
	"item_hurricane_pike",
}
local JUMP_SPELLS = {
	antimage_blink = true,
	queenofpain_blink = true,
	faceless_void_time_walk = true,
	puck_illusory_orb = true,
	mirana_leap = true,
	slark_pounce = true,
	magnataur_skewer = true,
	sandking_burrowstrike = true,
	storm_spirit_ball_lightning = true,
	ember_spirit_fire_remnant = true,
	void_spirit_astral_step = true,
	earth_spirit_rolling_boulder = true,
	pangolier_swashbuckle = true,
	morphling_waveform = true,
	phoenix_icarus_dive = true,
	tusk_snowball = true,
	riki_blink_strike = true,
	phantom_assassin_phantom_strike = true,
	chaos_knight_reality_rift = true,
	monkey_king_tree_dance = true,
	rattletrap_hookshot = true,
	primal_beast_onslaught = true,
	marci_companion_run = true,
	kez_grappling_claw = true,
	huskar_life_break = true,
	furion_teleportation = true,
	spirit_breaker_charge_of_darkness = true,
}
-- The casts that move the hero (for the fresh-cast check, EnemySpells via the cast callback): the jump items and
-- spells above, except Illusory Orb, whose cast only sends the orb (the move is Ethereal Jaunt), and Fire Remnant,
-- whose cast only sends a remnant (the move is Activate Fire Remnant); names as our hero files cast them
-- (hero_puck.lua puck_ethereal_jaunt, hero_ember_spirit.lua ember_spirit_activate_fire_remnant).
local JUMP_CASTS = {}
for _, name in ipairs(JUMP_ITEMS) do
	JUMP_CASTS[name] = true
end
for name in pairs(JUMP_SPELLS) do
	JUMP_CASTS[name] = true
end
JUMP_CASTS.puck_illusory_orb = nil
JUMP_CASTS.ember_spirit_fire_remnant = nil
JUMP_CASTS.puck_ethereal_jaunt = true
JUMP_CASTS.ember_spirit_activate_fire_remnant = true
EnemySpells.InstallCastProbe(JUMP_CASTS)
-- The newest jump cast the team saw this enemy hero make (EnemySpells.State: the callback's last report of it), as
-- seconds ago and the spell, or nil.
function X.RecentJumpCast(enemy, now)
	local heroName = enemy:GetUnitName()
	local bestAgo, bestName = nil, nil
	for name in pairs(JUMP_CASTS) do
		local _, entry = EnemySpells.State(heroName, name, now)
		if entry ~= nil and entry.lastObs ~= nil then
			local ago = now - entry.lastObs
			if ago >= 0 and (bestAgo == nil or ago < bestAgo) then
				bestAgo, bestName = ago, name
			end
		end
	end
	return bestAgo, bestName
end
-- The first jump item or learned jump spell of an enemy hero, or nil.
function X.EnemyJumper(enemy)
	for _, name in ipairs(JUMP_ITEMS) do
		local ok, slot = pcall(enemy.FindItemSlot, enemy, name)
		if ok and slot ~= nil and slot >= 0 and slot <= 5 then
			return name
		end
	end
	for slot = 0, 8 do
		local ability = enemy:GetAbilityInSlot(slot)
		if ability ~= nil and JUMP_SPELLS[ability:GetName()] and ability:GetLevel() > 0 then
			return ability:GetName()
		end
	end
	return nil
end
function X.SampleEnemyLastSeen(now)
	if now - (bot._dwLastSeenAt or -999) < LAST_SEEN_EVERY then
		return
	end
	bot._dwLastSeenAt = now
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		local info = GetHeroLastSeenInfo(playerId)
		local seen = info ~= nil and info[1] or nil
		if seen ~= nil and seen.location ~= nil then
			local ago = seen.time_since_seen or 0
			local sample = enemyLastSeen[playerId]
			if sample == nil then
				sample = { anchor = seen.location, since = now - ago }
				enemyLastSeen[playerId] = sample
			elseif (seen.location - sample.anchor):Length2D() > ShadowRealmRules.LANDING_RADIUS then
				-- A new spot: the sighting before it is kept as the approach.
				sample.prev = { loc = sample.loc, ago = sample.ago, at = sample.at }
				sample.anchor, sample.since = seen.location, now - ago
			end
			sample.loc, sample.ago, sample.at = seen.location, ago, now
		end
	end
end
-- An "appear" read: ShadowRealmRules.AppearIsJump with his last two last-seen samples, his jump item or spell and
-- the jump cast the team last saw him make. Returns accepted, why, and the fields for the logs (seen / ago: the
-- sighting the rule read, her distance to it, -1 none; spot: seconds since he was first seen at the newest spot, -1
-- none; landing: yes when the newest was his landing spot and the one before it was read; jumper: his jump item or
-- spell, or the jump cast; cast: seconds since that cast, -1 none).
function X.CheckAppear(enemy, dist, now)
	local playerId = enemy:GetPlayerID()
	local sample = playerId ~= nil and enemyLastSeen[playerId] or nil
	local o = { nowDist = dist, speed = enemy:GetCurrentMovementSpeed() or 0 }
	if sample ~= nil then
		o.seenDist = GetUnitToLocationDistance(bot, sample.loc)
		o.seenAgo = sample.ago + now - sample.at
		o.seenSpotAge = now - sample.since
		o.seenOffset = GetUnitToLocationDistance(enemy, sample.loc)
		if sample.prev ~= nil then
			o.prevDist = GetUnitToLocationDistance(bot, sample.prev.loc)
			o.prevAgo = sample.prev.ago + now - sample.prev.at
		end
	end
	local jumper = X.EnemyJumper(enemy)
	o.jumper = jumper ~= nil
	local castAgo, castName = X.RecentJumpCast(enemy, now)
	o.castAgo = castAgo
	local accepted, why, seenDist, seenAgo, landing = ShadowRealmRules.AppearIsJump(o)
	if why == "cast" then
		jumper = castName
	end
	return accepted,
		why,
		{
			seen = seenDist or -1,
			ago = seenAgo or -1,
			jumper = jumper or "-",
			spot = o.seenSpotAge or -1,
			landing = landing and "yes" or "no",
			cast = castAgo or -1,
		}
end
-- [SHy-DW] t= dark_willow jump-skip hero= why=walked|unseen|near|walk-reach to= seen= ago= jumper= spot= landing=
-- cast=: an enemy came out of the fog next to her and it was read as a walk, not a jump-in (at most once per 3s per
-- enemy). Fields as X.CheckAppear.
function X.LogJumpSkip(enemy, why, dist, info)
	local name = (string.gsub(enemy:GetUnitName(), "npc_dota_hero_", ""))
	bot._dwJumpSkipLog = bot._dwJumpSkipLog or {}
	if DotaTime() - (bot._dwJumpSkipLog[name] or -999) < 3 then
		return
	end
	bot._dwJumpSkipLog[name] = DotaTime()
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow jump-skip hero=%s why=%s to=%d seen=%d ago=%.1f jumper=%s spot=%.1f landing=%s cast=%.1f",
			DotaTime(),
			name,
			why,
			dist,
			info.seen,
			info.ago,
			info.jumper,
			info.spot,
			info.landing,
			info.cast
		)
	)
end
-- [SHy-DW] t= dark_willow jump-seen hero= from= to= ago= via=tracked|cast|last-seen|jumper jumper= spot= landing=
-- cast=: an enemy jump next to her was read, whether or not it casts the cornered realm (game 089 24:07: a 1v3
-- jump-in printed nothing). via=tracked: his unit was seen from= away ago= seconds before (kind=jump); else an appear
-- (X.CheckAppear: from= / ago= the sighting the rule read, -1 none). At most once per 3s per enemy.
function X.LogJumpSeen(enemy, jump, info)
	local name = (string.gsub(enemy:GetUnitName(), "npc_dota_hero_", ""))
	bot._dwJumpSeenLog = bot._dwJumpSeenLog or {}
	if DotaTime() - (bot._dwJumpSeenLog[name] or -999) < 3 then
		return
	end
	bot._dwJumpSeenLog[name] = DotaTime()
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow jump-seen hero=%s from=%d to=%d ago=%.1f via=%s jumper=%s spot=%.1f landing=%s cast=%.1f",
			DotaTime(),
			name,
			info ~= nil and info.seen or jump.from,
			jump.dist,
			info ~= nil and info.ago or jump.fromAgo,
			info ~= nil and jump.why or "tracked",
			jump.jumper,
			info ~= nil and info.spot or -1,
			info ~= nil and info.landing or "-",
			info ~= nil and info.cast or -1
		)
	)
end
function X.TrackEnemyJumps()
	local now = DotaTime()
	local trackedAgo = bot._dwTrackAt ~= nil and now - bot._dwTrackAt or nil
	if trackedAgo ~= nil and trackedAgo <= 0 then
		return
	end
	bot._dwTrackAt = now
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local dist = GetUnitToUnitDistance(bot, enemy)
			local loc = enemy:GetLocation()
			local last = enemySeen[enemy]
			-- His own move, not the change in her distance to him: her Blink closes that gap (game 092 via=tracked).
			local moved = nil
			if last ~= nil and last.loc ~= nil and loc ~= nil then
				moved = (loc - last.loc):Length2D()
			end
			local kind =
				ShadowRealmRules.Jump(last and last.dist, last and now - last.at or nil, dist, trackedAgo, moved)
			local why, info = nil, nil
			if kind == "appear" then
				local accepted
				accepted, why, info = X.CheckAppear(enemy, dist, now)
				if not accepted then
					X.LogJumpSkip(enemy, why, dist, info)
					kind = nil
				end
			end
			if kind ~= nil then
				bot._dwJump = {
					at = now,
					hero = enemy:GetUnitName(),
					kind = kind,
					from = last and last.dist or -1,
					dist = dist,
					why = why or "-",
					seen = info and info.seen or -1,
					ago = info and info.ago or -1,
					jumper = info and info.jumper or "-",
					fromAgo = last and now - last.at or -1,
				}
				X.LogJumpSeen(enemy, bot._dwJump, info)
			end
			if last == nil then
				last = {}
				enemySeen[enemy] = last
			end
			last.dist, last.at = dist, now
			if loc ~= nil then
				last.loc = Vector(loc.x, loc.y, loc.z or 0)
			end
		end
	end
	X.SampleEnemyLastSeen(now)
end
-- The cornered realm (ShadowRealmRules.Cornered): a disable on its way to her within 1200 (X.DisableIncoming: a stun
-- projectile, not Spirit Breaker's charge; the realm disjoints projectiles on cast, datafeed hero 119), 3+
-- enemy heroes within 900 and none of ours within 1200, or an enemy jump-in in the last 0.5s with more of them than
-- of us within 1200. Returns the trigger and the counts, or nil.
function X.ConsiderCorneredRealm()
	if not shadowRealmAbility:IsFullyCastable() or Fu.IsRealInvisible(bot) then
		return nil
	end
	local o = { enemiesNear = 0, alliesNear = 0, enemies = 0, ourHeroes = 1, jump = false }
	local okDisable, disable, src = pcall(X.DisableIncoming, ShadowRealmRules.DISABLE_RANGE, true)
	o.disable = okDisable and disable == true
	o.src = o.disable and src or nil
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local dist = GetUnitToUnitDistance(bot, enemy)
			if dist <= ShadowRealmRules.CORNER_RADIUS then
				o.enemiesNear = o.enemiesNear + 1
			end
			if dist <= ShadowRealmRules.FIGHT_RADIUS then
				o.enemies = o.enemies + 1
			end
		end
	end
	local allyRadius = math.max(ShadowRealmRules.CORNER_ALLY_RADIUS, ShadowRealmRules.FIGHT_RADIUS)
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, allyRadius, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			local dist = GetUnitToUnitDistance(bot, ally)
			if dist <= ShadowRealmRules.CORNER_ALLY_RADIUS then
				o.alliesNear = o.alliesNear + 1
			end
			if dist <= ShadowRealmRules.FIGHT_RADIUS then
				o.ourHeroes = o.ourHeroes + 1
			end
		end
	end
	local jump = bot._dwJump
	if jump ~= nil and DotaTime() - jump.at <= 0.5 then
		o.jump = true
		o.jumpInfo = jump
	end
	local trigger = ShadowRealmRules.Cornered(o)
	if trigger == nil then
		return nil
	end
	return trigger, o
end
-- [SHy-DW] t= dark_willow realm-cornered trigger=disable|crowd|jump hp= near= allies= enemies= ours= src=
-- jump=<hero> kind=jump|appear from= to= seen= ago= why= jumper= mode=, right after the rule=cornered cast line (once per cast).
-- near: enemy heroes within 900; allies: ours within 1200 (her not counted); enemies / ours: within 1200 (ours with
-- her); src: the disable on its way (projectile, -: none); from / to: the jumper's last and current distance
-- (from=-1: not seen before, kind=appear); seen / ago: for kind=appear, her distance to his last-seen spot and its age
-- (GetHeroLastSeenInfo); why: last-seen | jumper (ShadowRealmRules.AppearIsJump); jumper: his jump item or spell.
function X.LogCorneredRealm(trigger, o)
	local jump = o.jumpInfo
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow realm-cornered trigger=%s hp=%.2f near=%d allies=%d enemies=%d ours=%d src=%s jump=%s kind=%s from=%d to=%d seen=%d ago=%.1f why=%s jumper=%s mode=%d",
			DotaTime(),
			trigger,
			Fu.GetHP(bot),
			o.enemiesNear,
			o.alliesNear,
			o.enemies,
			o.ourHeroes,
			o.src or "-",
			jump ~= nil and (string.gsub(jump.hero, "npc_dota_hero_", "")) or "-",
			jump ~= nil and jump.kind or "-",
			jump ~= nil and jump.from or -1,
			jump ~= nil and jump.dist or -1,
			jump ~= nil and jump.seen or -1,
			jump ~= nil and jump.ago or -1,
			jump ~= nil and jump.why or "-",
			jump ~= nil and jump.jumper or "-",
			bot:GetActiveMode()
		)
	)
end
-- Real enemy heroes and our heroes (her included) within ShadowRealmRules.FIGHT_RADIUS (1200). The enemies are the
-- visible ones or, when more, the heroes whose last-seen spot (team vision, seen in the last 3s) or incoming TP is
-- within the radius (Fu.Utils.GetLastSeenEnemyIdsNearLocation, by player ID: illusions don't count). #48 game 100
-- t=1796: in one second shadow-realm-skip why=outnumbered enemies=5, then a cast at enemies=3 once Templar
-- Assassin's Meld and the fog hid two; she held the realm 0.13s, was caught by four and died at t=1804.
function X.FightCounts()
	local radius = ShadowRealmRules.FIGHT_RADIUS
	local enemies, ourHeroes = 0, 1
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemies = enemies + 1
		end
	end
	enemies = math.max(enemies, #Fu.Utils.GetLastSeenEnemyIdsNearLocation(bot:GetLocation(), radius))
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, radius, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			ourHeroes = ourHeroes + 1
		end
	end
	return enemies, ourHeroes
end
-- Her own HP every 0.2s over the last ~1.5s (EnemySpells.AddHpSample), for the danger realm: the loss rate and "hit
-- in the last second" (#203). Every think, before anything returns.
local ownHpSamples = {}
function X.SampleOwnHp()
	if not bot:IsAlive() then
		for i = #ownHpSamples, 1, -1 do
			ownHpSamples[i] = nil
		end
		return
	end
	EnemySpells.AddHpSample(ownHpSamples, DotaTime(), bot:GetHealth())
end
-- The units whose attack target is her (#203, maintainer decision game 101: "any danger that may kill her"): enemy
-- heroes (illusions too: the realm drops them as well), lane creeps and summons, neutrals, Roshan and towers. Each
-- one's right-click per second after her armour (GetAttackDamage / GetSecondsPerAttack). Returns the count, the summed
-- damage per second, and the source that deals the most: heroes | creeps | neutrals | roshan | tower ("spells" when no
-- unit attacks her).
local DANGER_RADIUS = 1200
function X.ReadAttackers()
	local count, dps = 0, 0
	local bySource = {}
	local seen = {}
	local function add(unit, source)
		if seen[unit] or not Fu.IsValid(unit) or unit:GetAttackTarget() ~= bot then
			return
		end
		seen[unit] = true
		local ok, rate = pcall(function()
			return bot:GetActualIncomingDamage(unit:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
				/ math.max(0.2, unit:GetSecondsPerAttack())
		end)
		if not ok or type(rate) ~= "number" or rate ~= rate or rate < 0 then
			rate = 0
		end
		count = count + 1
		dps = dps + rate
		bySource[source] = (bySource[source] or 0) + rate
	end
	for _, unit in pairs(Fu.GetNearbyHeroes(bot, DANGER_RADIUS, true, BOT_MODE_NONE) or {}) do
		add(unit, "heroes")
	end
	-- Neutrals first: whether GetNearbyCreeps(r, true) also lists them is unverified; `seen` counts a unit once.
	for _, unit in pairs(bot:GetNearbyNeutralCreeps(DANGER_RADIUS) or {}) do
		if Fu.IsValid(unit) then
			add(unit, unit:GetUnitName() == "npc_dota_roshan" and "roshan" or "neutrals")
		end
	end
	for _, unit in pairs(bot:GetNearbyCreeps(DANGER_RADIUS, true) or {}) do
		add(unit, "creeps")
	end
	for _, unit in pairs(bot:GetNearbyTowers(1000, true) or {}) do
		add(unit, "tower")
	end
	local source, best = "spells", -1
	for name, rate in pairs(bySource) do
		if rate > best or rate == best and name < source then
			source, best = name, rate
		end
	end
	return count, dps, source
end
-- The danger realm (ShadowRealmRules.Danger), in any mode: hit in the last second, and dying within ~3s to what hits
-- her, or under 35% HP. Before the Fu.CanNotUseAbility gate of X.SkillsComplement: game 101 t=1660, Roshan on her in
-- retreat, `[SHy-STUCK] ... action=6 using=true` for a second while she went from 40% to 4%. Its own narrower gate:
-- stunned, silenced, hexed, nightmared, invisible, a channel that is not her TP. During her TP channel it casts only
-- when she would die before the TP lands (the cast ends the channel).
-- The realm is an escape realm (why=retreat, rule=danger): the hold walks her home, and the realm TP may go out.
-- [SHy-DW] t= dark_willow realm-danger why=ttd|low-hit src= ttd= hp= attackers= dps= loss= tp= mode=, right after the
-- shadow-realm-cast line (once per cast). realm-danger-skip why=dot-kills|tp-first ... at most once per 3s.
function X.ConsiderDangerRealm()
	if bot._dwRealm ~= nil or not shadowRealmAbility:IsFullyCastable() then
		return false
	end
	if
		not bot:IsAlive()
		or bot:IsStunned()
		or bot:IsSilenced()
		or bot:IsHexed()
		or bot:IsNightmared()
		or Fu.IsRealInvisible(bot)
	then
		return false
	end
	local now = DotaTime()
	if not ShadowRealmRules.RecentDrop(ownHpSamples, now, 1.0) then
		return false
	end
	local teleporting = bot:HasModifier("modifier_teleporting")
	if bot:IsChanneling() and not teleporting then
		return false
	end
	local attackers, attackDps, source = X.ReadAttackers()
	local duration = shadowRealmAbility:GetSpecialValueFloat("duration")
	if duration <= 0 then
		duration = ShadowRealmRules.DURATION
	end
	local tpLeft = nil
	if teleporting then
		tpLeft = Fu.GetModifierTime(bot, "modifier_teleporting")
	end
	local loss = EnemySpells.LossRate(ownHpSamples, now)
	local cast, ttd, why = ShadowRealmRules.Danger({
		hp = Fu.GetHP(bot),
		health = bot:GetHealth(),
		attackDps = attackDps,
		attackers = attackers,
		lossRate = loss,
		hit = true,
		dot = Fu.HasDamageOverTimeDebuff(bot),
		duration = duration,
		tpLeft = tpLeft,
	})
	local line = string.format(
		"why=%s src=%s ttd=%.1f hp=%.2f attackers=%d dps=%.0f loss=%.0f tp=%s mode=%d",
		why,
		source,
		ttd,
		Fu.GetHP(bot),
		attackers,
		attackDps,
		loss,
		tpLeft ~= nil and string.format("%.1f", tpLeft) or "-",
		bot:GetActiveMode()
	)
	if not cast then
		if (why == "dot-kills" or why == "tp-first") and now >= (bot._dwDangerSkipLogAt or -999) then
			bot._dwDangerSkipLogAt = now + 3
			pcall(print, string.format("[SHy-DW] t=%.0f dark_willow realm-danger-skip %s", now, line))
		end
		return false
	end
	X.StartShadowRealm("retreat", nil, "danger")
	pcall(print, string.format("[SHy-DW] t=%.0f dark_willow realm-danger %s", now, line))
	bot:Action_UseAbility(shadowRealmAbility)
	return true
end
-- Any disable on its way to her (#343, maintainer after game 103: "willow should handle any incoming stuns, on the
-- other hand all spiritbreaker enemy hero should handle incoming charges"): a stun projectile within range. Her own
-- Spirit Breaker charge read (probe, heading fallback, TP block) is gone: #343 reads the charge for every hero and
-- blocks every hero's TP into it. Returns true, "projectile"; or false, "charge" (with #343's Fu.IsDisableIncoming in
-- the build, an enemy Spirit Breaker's charge at her within range); or false.
--
-- A charge at her is not a realm trigger: the maintainer reported on 2026-12-01 that Spirit Breaker's charge still
-- reaches her inside Shadow Realm, so a realm cast against it is wasted. Whether an untargetable unit drops a charge
-- already running is unverified (Valve hero data for heroes 71 and 119 says nothing about it); we act on his report.
-- The charge comes back as false, "charge"; with logSkip (the cornered check, the realm ready) it prints
-- [SHy-DW] t= dark_willow realm-skip why=charge-not-dodged sbDist= eta= hp= (at most every 3s).
function X.DisableIncoming(range, logSkip)
	if Fu.IsStunProjectileIncoming(bot, range) then
		return true, "projectile"
	end
	local read = Fu.IsDisableIncoming
	if read ~= nil and read(bot, range) then
		if logSkip and DotaTime() >= (bot._dwChargeSkipLogAt or -999) then
			bot._dwChargeSkipLogAt = DotaTime() + 3
			local breaker, eta = nil, nil
			if Fu.IncomingCharge ~= nil then
				breaker, eta = Fu.IncomingCharge(bot)
			end
			pcall(
				print,
				string.format(
					"[SHy-DW] t=%.0f dark_willow realm-skip why=charge-not-dodged sbDist=%d eta=%.1f hp=%.2f",
					DotaTime(),
					breaker ~= nil and GetUnitToUnitDistance(bot, breaker) or -1,
					eta or -1,
					Fu.GetHP(bot)
				)
			)
		end
		return false, "charge"
	end
	return false, nil
end
-- The Bramble Maze mana gate (BrambleRules.Skip, #203 game 101), at the call site so it covers every cast branch of
-- X.ConsiderBrambleMaze (the zone, engage and retreat casts). The zone is the 500 placement_range (datafeed hero 119)
-- around the cast point. An interrupt: an enemy hero in it channeling, casting an ultimate or teleporting. A real fight: a team
-- fight, an allied hero attacking an enemy hero in the zone, or one there under 50% HP.
-- [SHy-DW] t= dark_willow bramble-skip why=lane-no-fight|mana mp= reserve= cost= enemies= mode=, at most once per 3s;
-- bramble-cast why=interrupt|retreat|fight|mana-ok ... for a cast it lets out, at most once per 2s.
function X.BrambleAllowed(location)
	if location == nil or type(location) == "number" then
		return true
	end
	local zoneRadius = brambleMazeAbility:GetSpecialValueInt("placement_range")
	if zoneRadius <= 0 then
		zoneRadius = 500
	end
	local zone = zoneRadius + 100
	local interrupt, lowTarget, allyOnTarget = false, false, false
	local inZone = {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(location, zone) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			inZone[enemy] = true
			-- What the root can stop (the interrupt branch's own test), not any cast point: that read every lane cast as one.
			if
				enemy:IsChanneling()
				or Fu.IsCastingUltimateAbility(enemy)
				or enemy:HasModifier("modifier_teleporting")
			then
				interrupt = true
			end
			if Fu.GetHP(enemy) < BrambleRules.LOW_TARGET_HP then
				lowTarget = true
			end
		end
	end
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			local target = ally:GetAttackTarget()
			if target ~= nil and inZone[target] then
				allyOnTarget = true
			end
		end
	end
	local realmCost = shadowRealmAbility:IsTrained() and shadowRealmAbility:GetManaCost() or 0
	local crownCost = cursedCrownAbility:IsTrained() and cursedCrownAbility:GetManaCost() or 0
	local cost = brambleMazeAbility:GetManaCost()
	local skip, reserve = BrambleRules.Skip({
		now = DotaTime(),
		interrupt = interrupt,
		retreating = isRetreating,
		teamFight = isInTeamFight,
		allyOnTarget = allyOnTarget,
		lowTarget = lowTarget,
		mana = bot:GetMana(),
		cost = cost,
		realmCost = realmCost,
		crownCost = crownCost,
	})
	if skip == nil then
		-- The cast that goes out (#166's own bramble lines print before this gate, also for a skipped cast).
		if DotaTime() >= (bot._dwBrambleOkLogAt or -999) then
			bot._dwBrambleOkLogAt = DotaTime() + 2
			pcall(
				print,
				string.format(
					"[SHy-DW] t=%.0f dark_willow bramble-cast why=%s mp=%.2f mana=%d reserve=%d cost=%d mode=%d",
					DotaTime(),
					interrupt and "interrupt"
						or isRetreating and "retreat"
						or (isInTeamFight or allyOnTarget or lowTarget) and "fight"
						or "mana-ok",
					Fu.GetMP(bot),
					math.floor(bot:GetMana()),
					math.floor(reserve),
					math.floor(cost),
					bot:GetActiveMode()
				)
			)
		end
		return true
	end
	if DotaTime() >= (bot._dwBrambleSkipLogAt or -999) then
		bot._dwBrambleSkipLogAt = DotaTime() + 3
		local enemies = 0
		for _ in pairs(inZone) do
			enemies = enemies + 1
		end
		pcall(
			print,
			string.format(
				"[SHy-DW] t=%.0f dark_willow bramble-skip why=%s mp=%.2f mana=%d reserve=%d cost=%d enemies=%d mode=%d",
				DotaTime(),
				skip,
				Fu.GetMP(bot),
				math.floor(bot:GetMana()),
				math.floor(reserve),
				math.floor(cost),
				enemies,
				bot:GetActiveMode()
			)
		)
	end
	return false
end
-- [SHy-DW] t= dark_willow shadow-realm-skip kind=attack|retreat why=low-hp|outnumbered|full-hp hp= enemies= allies=
-- (allies: our heroes within 1200, her included): a realm the old rules would have cast. Once per 5s.
function X.LogRealmSkip(kind, why, enemies, ourHeroes)
	if DotaTime() < (bot._dwRealmSkipLogAt or -999) then
		return
	end
	bot._dwRealmSkipLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow shadow-realm-skip kind=%s why=%s hp=%.2f enemies=%d allies=%d mode=%d",
			DotaTime(),
			kind,
			why,
			hpRatio or -1,
			enemies,
			ourHeroes,
			bot:GetActiveMode()
		)
	)
end
-- The realm she is in (bot._dwRealm): why (attack | dodge | retreat), the cast time, the target, her attack range
-- at the cast (GetAttackRange may already add the +600 inside the realm) and the bonus values from the ability.
function X.StartShadowRealm(why, target, rule)
	local bonusRange = shadowRealmAbility:GetSpecialValueInt("attack_range_bonus")
	if bonusRange <= 0 then
		bonusRange = 600
	end
	local maxTime = shadowRealmAbility:GetSpecialValueFloat("max_damage_duration")
	if maxTime <= 0 then
		maxTime = ShadowRealmRules.MAX_DAMAGE_TIME
	end
	local duration = shadowRealmAbility:GetSpecialValueFloat("duration")
	if duration <= 0 then
		duration = ShadowRealmRules.DURATION
	end
	bot._dwRealm = {
		why = why or "retreat",
		rule = rule or why or "retreat",
		at = DotaTime(),
		target = target,
		baseRange = bot:GetAttackRange(),
		bonusRange = bonusRange,
		maxDamage = shadowRealmAbility:GetSpecialValueInt("damage"),
		maxTime = maxTime,
		duration = duration,
		tp = "-",
		-- Deaths at the cast: a higher count later means she died in or right after the realm (#48).
		deaths = GetHeroDeaths(bot:GetPlayerID()) or 0,
		-- Her last attack time at the cast: a change means her own attack ended the realm (the early-drop line).
		lastAttack = bot:GetLastAttackTime(),
		-- The cast order (#203, game 079 t=356: re-sent 14 times in one second, every think): one order, then
		-- ShadowRealmRules.CastStep checks it took; orders= and took= go on the end line.
		orders = 1,
		orderAt = 0,
		-- The escape walk (#203 item 10, game 099 t=1230-1234: she died 8 from where she cast it): where she cast it,
		-- her last spot, move orders sent, ticks run, why no move went out (RealmMoveBlocker) and her lowest move speed.
		startLoc = bot:GetLocation(),
		moves = 0,
		ticks = 0,
		block = {},
		minMs = bot:GetCurrentMovementSpeed(),
	}
	-- An escape realm holds her other orders (#203 item 1, game 073: 4 rule=hit realms in push / defend ended by
	-- her own attack, drop-act=4 attacked=yes): the outpost mode takes her and gives no order
	-- (mode_outpost_generic.lua reads bot._dwEscapeHoldUntil), the item think runs only X.CastHoldTick (no last-hit,
	-- tower-aggro or item order), and the realm tick walks her home. Cleared when the realm ends.
	if why == "retreat" then
		local holdUntil = DotaTime() + duration + 0.3
		bot._dwRealm.hold = true
		bot._dwEscapeHoldUntil = holdUntil
		bot._castHoldUntil = holdUntil
	else
		-- Any realm: until the cast takes, the same item-think hold, which also skips the wrapped mode Thinks
		-- (global_overrides.lua OhaCastGuard), so no other order replaces the cast. Cleared once it took.
		bot._dwRealm.castHold = true
		bot._castHoldUntil = math.max(bot._castHoldUntil or -999, DotaTime() + ShadowRealmRules.CAST_GIVE_UP + 0.1)
	end
	local enemies, ourHeroes = X.FightCounts()
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow shadow-realm-cast why=%s target=%s dist=%d hp=%.2f mode=%d rule=%s enemies=%d allies=%d",
			DotaTime(),
			tostring(why),
			target ~= nil and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "-",
			target ~= nil and GetUnitToUnitDistance(bot, target) or -1,
			Fu.GetHP(bot),
			bot:GetActiveMode(),
			tostring(rule or why),
			enemies,
			ourHeroes
		)
	)
end
-- [SHy-DW] t= dark_willow shadow-realm why=attack|dodge|retreat held= ended= release= tp= dist= mod= invuln= ... rule=, one
-- line per realm when it ends. held: seconds from the cast to the release order (attack) or to the end; ended: when
-- the realm was seen to end (the hit landed; about 5.2 when it ran out, or when the modifier was never seen).
-- release=died: she died in the realm or the tick stopped (her think doesn't run while dead); t=, held= and ended=
-- are then from the last tick she was alive (game 068: the lines printed at respawn, 18-51s late, held=51.10).
-- endedAt: that time (default now). Both reasons are kept when she dies after a release (release=mode+died).
-- An early drop (the modifier gone before the realm could run out, release=-) adds what she was doing:
-- drop-mode=<mode at the last tick in the realm>><mode now> drop-act=<action type then>><now> attacked=yes|no (her
-- last attack time changed since the cast: her own attack ended it).
function X.EndShadowRealm(realm, since, endedAt)
	bot._dwRealm = nil
	if realm.hold or realm.castHold then
		bot._dwEscapeHoldUntil = nil
		bot._castHoldUntil = nil
	end
	local target = realm.target
	local dist = -1
	if target ~= nil and not target:IsNull() and target:IsAlive() and target:CanBeSeen() then
		dist = GetUnitToUnitDistance(bot, target)
	end
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow shadow-realm why=%s held=%.2f ended=%.2f release=%s tp=%s threat=%s target=%s dist=%d mod=%s invuln=%s orders=%d took=%s hold=%s rule=%s moved=%d moves=%d ticks=%d blocker=%s minMs=%d unsafe=%s",
			endedAt or DotaTime(),
			realm.why,
			realm.releasedAt or since,
			since,
			tostring(realm.released or "-"),
			tostring(realm.tp),
			tostring(realm.tpBy or "-"),
			target ~= nil and not target:IsNull() and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "-",
			dist,
			realm.modSeen ~= nil and string.format("%.2f", realm.modSeen) or "no",
			tostring(realm.invuln == true),
			realm.orders or 1,
			realm.tookAt ~= nil and string.format("%.2f", realm.tookAt) or "no",
			realm.hold and "yes" or "no",
			tostring(realm.rule or realm.why),
			X.RealmMoved(realm),
			realm.moves or 0,
			realm.ticks or 0,
			ShadowRealmRules.TopBlocker(realm.block),
			math.floor(realm.minMs or -1),
			tostring(realm.unsafe or "-")
		) .. (realm.drop or "")
	)
end
-- What hurt or threatens her, for the realm TP: an enemy hero's hit in the last 6s, a tower's, an enemy summon within
-- 900 (ShadowRealmRules.IsSummon: a brewling, a treant, a dominated neutral; not a lane creep or a ward) or a creep's
-- hit. Whether WasRecentlyDamagedByCreep counts a summon's hit is unverified, so the summon test comes first.
-- Returns "hero" | "tower" | "summon" | "creep", or nil.
function X.RealmThreat()
	if bot:WasRecentlyDamagedByAnyHero(6.0) then
		return "hero"
	end
	if bot:WasRecentlyDamagedByTower(6.0) then
		return "tower"
	end
	local enemyTeam = GetOpposingTeam()
	for _, unit in pairs(bot:GetNearbyCreeps(900, true) or {}) do
		if Fu.IsValid(unit) and ShadowRealmRules.IsSummon(unit:GetUnitName(), unit:GetTeam() == enemyTeam) then
			return "summon"
		end
	end
	if bot:WasRecentlyDamagedByCreep(6.0) then
		return "creep"
	end
	return nil
end
-- Another allied hero within 1500 in the attack mode (the TP rule's attackingAllies, without herself).
function X.AllyFighting()
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1500, false, BOT_MODE_ATTACK) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			return true
		end
	end
	return false
end
-- Her TP: the TP slot (15) or Boots of Travel in the main slots, ready.
function X.TeleportItem()
	for _, name in ipairs({ "item_tpscroll", "item_travel_boots", "item_travel_boots_2" }) do
		local slot = bot:FindItemSlot(name)
		if slot == 15 or slot >= 0 and slot <= 5 then
			local item = bot:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() and item:IsFullyCastable() then
				return item
			end
		end
	end
	return nil
end
-- Why no move order went out on an escape-realm tick (the end line's blocker=): stunned | hexed | channel | casting |
-- using | queued | invuln | other.
function X.RealmMoveBlocker()
	if bot:IsStunned() then
		return "stunned"
	end
	if bot:IsHexed() then
		return "hexed"
	end
	if bot:IsChanneling() then
		return "channel"
	end
	if bot:IsCastingAbility() then
		return "casting"
	end
	if bot:IsUsingAbility() then
		return "using"
	end
	if Fu.HasQueuedAction(bot) then
		return "queued"
	end
	if bot:IsInvulnerable() then
		return "invuln"
	end
	return "other"
end
-- How far she got from the spot where she cast the realm (her last tick in it), or -1.
function X.RealmMoved(realm)
	local a, b = realm.startLoc, realm.lastLoc
	if a == nil or b == nil then
		return -1
	end
	return math.floor(math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2))
end
function X.NoteRealmBlock(realm, why)
	realm.block = realm.block or {}
	realm.block[why] = (realm.block[why] or 0) + 1
end
-- The escape realm turns unsafe (ShadowRealmRules.Unsafe): once per realm, [SHy-DW] realm-unsafe why= ... The TP
-- gates that keep a safe realm walking give way (ShadowRealmRules.TpSkipStands); the walk goes on either way.
function X.CheckRealmUnsafe(realm, since)
	if realm.unsafe ~= nil then
		return
	end
	local maxHealth = math.max(1, bot:GetMaxHealth())
	local lost = realm.hpAtTook ~= nil and (realm.hpAtTook - bot:GetHealth()) / maxHealth or 0
	local why = ShadowRealmRules.Unsafe({
		lost = lost,
		dot = Fu.HasDamageOverTimeDebuff(bot),
		-- a stun projectile (X.DisableIncoming; not Spirit Breaker's charge, see there)
		stunIncoming = X.DisableIncoming(800),
	})
	if why == nil then
		return
	end
	realm.unsafe = why
	pcall(
		print,
		string.format(
			"[SHy-DW] t=%.0f dark_willow realm-unsafe why=%s since=%.1f hp=%.2f lost=%.2f tp=%s rule=%s",
			DotaTime(),
			why,
			since,
			Fu.GetHP(bot),
			lost,
			tostring(realm.tp),
			tostring(realm.rule or realm.why)
		)
	)
end
-- An escape realm: TP home at once, so the 3s channel ends inside the 5s untargetable time (#48, game 067 17:06:
-- realm, then a walk, a TP 4s later, dead after the realm ended). The generic TP rule waits out an enemy tower
-- within 888 (she was 320 from one); towers can't target her in the realm. HP under 0.45 and over 4900 from the
-- fountain, hit by a hero in the last 6s, no ally fighting within 1500: the gates of the TP rule's own retreat TP
-- (ability_item_usage_generic.lua 撤退:2: HP under 15% + 24% per enemy hero within 1600, at most 45%), and its
-- channel gates that still apply (Usage.TpGatesClosed: rooted, already teleporting, Nethertoxin, Macropyre) plus a
-- hero script's own TP hold (bot._noTpUntil). tp=ordered until the channel shows; up to 3 orders while it fits
-- (a TP scroll can't start rooted: items_all.txt ROOT_DISABLES), then tp=now, or tp=failed.
-- "Hit by a hero" also takes a tower's hit, an enemy summon within 900 or a creep's hit (X.RealmThreat, threat= on the
-- end line), and a skip-safe is looked at again every 0.25s while the TP still fits (#203, game 087 28:29: cast at
-- 0.31 HP after her T3 dive, tp=skip-safe on the first tick, then a storm brewling's Cyclone at 28:33 and an earth
-- brewling's Hurl Boulder at 28:34; she died to brewlings and lane creeps at 28:37 with no enemy hero near).
function X.ShadowRealmTeleport(realm, since, castDone)
	local recheck = realm.tp == "skip-safe"
	if not castDone or realm.tp ~= "-" and realm.tp ~= "ordered" and not recheck then
		return false
	end
	if recheck and since - (realm.tpCheckAt or 0) < 0.25 then
		return false
	end
	if realm.tp == "ordered" and since - realm.tpAt < 0.4 then
		return false
	end
	local fits = ShadowRealmRules.TpFits(since, realm.duration, ShadowRealmRules.TP_CHANNEL, 0.3)
	if realm.tp == "ordered" then
		if not fits or realm.tpTries >= 3 then
			realm.tp = "failed"
			return false
		end
	else
		realm.tpCheckAt = since
		if recheck and not fits then
			-- Keep skip-safe: the reason it never went out.
			return false
		end
		realm.tp = "-"
		local threat = X.RealmThreat()
		realm.tpBy = threat
		local enemyCount = #Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
		local hpLine = math.min(0.15 + 0.24 * enemyCount, 0.45)
		local tp = X.TeleportItem()
		if tp == nil then
			realm.tp = "none"
		elseif not fits then
			realm.tp = "late"
		elseif Fu.GetHP(bot) >= hpLine then
			realm.tp = "skip-hp"
		elseif bot:DistanceFromFountain() <= 4900 then
			realm.tp = "skip-near"
		elseif threat == nil and ShadowRealmRules.TpSkipStands("skip-safe", realm.unsafe) then
			-- Not when area damage or damage over time is on her in the realm (ShadowRealmRules.TpSkipStands).
			realm.tp = "skip-safe"
		elseif X.AllyFighting() then
			realm.tp = "skip-allies"
		elseif
			bot:IsRooted()
			or bot:HasModifier("modifier_teleporting")
			or bot:HasModifier("modifier_viper_nethertoxin")
			or bot:HasModifier("modifier_jakiro_macropyre_burn")
			or DotaTime() < (bot._noTpUntil or -999)
		then
			realm.tp = "skip-gate"
		end
		if realm.tp ~= "-" then
			return false
		end
		realm.tpTries = 0
	end
	local tp = X.TeleportItem()
	if tp == nil then
		realm.tp = realm.tp == "ordered" and "failed" or "none"
		return false
	end
	realm.tp = "ordered"
	realm.tpAt = since
	realm.tpTries = realm.tpTries + 1
	bot:Action_UseAbilityOnLocation(tp, Fu.GetTeamFountain())
	return true
end
-- Every think while she is in a realm. Attack realm: keep within attack range + 600 of the target and hold the hit
-- until the bonus is full (ShadowRealmRules.HoldStep), then one attack. Retreat realm: the TP. Returns true when it
-- gave an order the spells below must not replace (the hit, the TP); hold moves return false so a spell can still go
-- out. Also called by the attack mode's Think (bot._attackHold), in place of its attack order.
function X.ShadowRealmTick()
	local realm = bot._dwRealm
	if realm == nil then
		return false
	end
	local since = DotaTime() - realm.at
	-- Dead, a death since the cast, or the realm older than its duration + 1s (the tick missed its end: her think
	-- does not run while dead): end it at the last tick she was alive, release=died (release=stale when no death
	-- was counted, e.g. the think stopped for another reason). A death on the tick the duration elapses is not
	-- visible yet (game 092 t=2074): that tick waits (ShadowRealmRules.HoldRanOut) so this check still runs.
	local deaths = GetHeroDeaths(bot:GetPlayerID()) or 0
	local died = not bot:IsAlive() or deaths > (realm.deaths or deaths)
	if died or since > realm.duration + 1 then
		local last = realm.lastTick or 0
		realm.released = ShadowRealmRules.JoinRelease(realm.released, died and "died" or "stale")
		realm.releasedAt = realm.releasedAt or last
		X.EndShadowRealm(realm, last, realm.at + last)
		return false
	end
	realm.lastTick = since
	realm.lastLoc = bot:GetLocation()
	realm.ticks = (realm.ticks or 0) + 1
	realm.minMs = math.min(realm.minMs or 9999, bot:GetCurrentMovementSpeed() or 9999)
	local inRealm = bot:HasModifier("modifier_dark_willow_shadow_realm_buff")
	if inRealm and realm.modSeen == nil then
		realm.modSeen = since
		realm.invuln = bot:IsInvulnerable()
	end
	-- The cast went out: the modifier is on, or the ability went on cooldown (in case the modifier name is wrong).
	local castDone = inRealm or shadowRealmAbility:GetCooldownTimeRemaining() > 0
	if castDone and realm.tookAt == nil then
		realm.tookAt = since
		realm.hpAtTook = bot:GetHealth()
		if realm.castHold then
			realm.castHold = nil
			bot._castHoldUntil = nil
		end
	end
	if not castDone then
		-- Waiting for the one cast order to take (ShadowRealmRules.CastStep): no new order every think, at most a
		-- spaced re-send, and the cast line is printed only once (X.StartShadowRealm). True: nothing else may
		-- replace the order this think (the spells below, the attack mode through bot._attackHold).
		local step = ShadowRealmRules.CastStep(since, since - (realm.orderAt or 0), realm.orders or 1)
		if step == "give-up" then
			realm.released = realm.released or "no-cast"
			realm.drop = string.format(
				" block=%s act=%d mode=%d",
				X.CastBlocker(),
				bot:GetCurrentActionType() or -1,
				bot:GetActiveMode()
			)
			X.EndShadowRealm(realm, since)
			return false
		end
		if step == "resend" and not Fu.CanNotUseAbility(bot) then
			realm.orders = (realm.orders or 1) + 1
			realm.orderAt = since
			bot:Action_UseAbility(shadowRealmAbility)
		end
		return true
	end
	local ranOut = since > realm.duration + 0.2
	local modifierGone = realm.modSeen ~= nil and not inRealm
	if ranOut or modifierGone then
		local early = modifierGone and ShadowRealmRules.EarlyDrop(realm.released, since, realm.duration)
		if early then
			realm.drop = string.format(
				" drop-mode=%d>%d drop-act=%d>%d attacked=%s",
				realm.tickMode or -1,
				bot:GetActiveMode(),
				realm.tickAct or -1,
				bot:GetCurrentActionType() or -1,
				bot:GetLastAttackTime() ~= realm.lastAttack and "yes" or "no"
			)
		end
		-- The realm reached its end (the duration elapsed, or the modifier dropped at its natural end) while she
		-- still reads as alive. Hold this think: a death on it is counted after the think (game 092 t=2074,
		-- held=5.23 release=-). The next think, or the respawn, says release=died. One line, the existing
		-- shadow-realm end line. An attack realm runs this tick twice in one frame. The hold counts only on a
		-- later frame.
		local heldAlready = realm.ranOutAt ~= nil and DotaTime() > realm.ranOutAt
		if ShadowRealmRules.HoldRanOut(realm.released, heldAlready, ranOut or modifierGone, early) then
			realm.ranOutAt = DotaTime()
			return false
		end
		X.EndShadowRealm(realm, since)
		return false
	end
	if inRealm then
		realm.tickMode, realm.tickAct = bot:GetActiveMode(), bot:GetCurrentActionType()
	end
	if realm.tp == "ordered" and bot:IsChanneling() then
		realm.tp = "now"
	end
	if bot:IsChanneling() or bot:IsCastingAbility() or Fu.CanNotUseAction(bot) then
		if realm.why == "retreat" and realm.tp ~= "now" then
			X.NoteRealmBlock(realm, X.RealmMoveBlocker())
		end
		return false
	end
	if realm.why == "retreat" then
		X.CheckRealmUnsafe(realm, since)
		if X.ShadowRealmTeleport(realm, since, castDone) then
			return true
		end
		-- Move-only while the escape realm runs (#203 item 1): one move home every think, so neither her idle
		-- auto-attack nor a mode's attack order ends the realm. Not while a TP order is going out (a move would
		-- cancel it; the channel itself returned above). False: a spell may still go out after the move.
		if realm.hold and realm.tp ~= "ordered" then
			bot:Action_MoveToLocation(Fu.GetTeamFountain())
			realm.moves = (realm.moves or 0) + 1
			if bot:IsRooted() then
				X.NoteRealmBlock(realm, "rooted")
			end
		elseif realm.tp == "ordered" then
			X.NoteRealmBlock(realm, "tp-order")
		else
			X.NoteRealmBlock(realm, "no-hold")
		end
		return false
	end
	if realm.why ~= "attack" or realm.released ~= nil or not castDone then
		return false
	end
	local target = realm.target
	if not Fu.IsValidHero(target) or not target:CanBeSeen() then
		realm.released, realm.releasedAt = "target-gone", since
		return false
	end
	if bot:GetActiveMode() ~= BOT_MODE_ATTACK then
		realm.released, realm.releasedAt = "mode", since
		return false
	end
	local holdRange = realm.baseRange + realm.bonusRange
	local dist = GetUnitToUnitDistance(bot, target)
	local bonusNow = ShadowRealmRules.BonusDamage(realm.maxDamage, since, realm.maxTime)
	local hitNow = target:GetActualIncomingDamage(bonusNow, DAMAGE_TYPE_MAGICAL)
		+ target:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
	local killNow = target:GetHealth() <= hitNow
	local allyNeeds = false
	for _, ally in pairs(Fu.GetNearbyHeroes(target, 900, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() then
			-- An ally next to a nearly dead target finishes it anyway.
			if Fu.GetHP(target) < 0.15 and GetUnitToUnitDistance(ally, target) <= 700 then
				killNow = true
			end
			if
				Fu.GetHP(ally) < 0.35
				and (target:GetAttackTarget() == ally or ally:WasRecentlyDamagedByHero(target, 1.0))
			then
				allyNeeds = true
			end
		end
	end
	local action, why = ShadowRealmRules.HoldStep({
		since = since,
		maxTime = realm.maxTime,
		dist = dist,
		holdRange = holdRange,
		predictedDist = GetUnitToLocationDistance(bot, target:GetExtrapolatedLocation(0.5)),
		canFollow = bot:GetCurrentMovementSpeed() > target:GetCurrentMovementSpeed() + 10,
		killNow = killNow,
		allyNeeds = allyNeeds,
	})
	if action == "attack" then
		realm.released, realm.releasedAt = why, since
		bot:Action_AttackUnit(target, true)
		return true
	end
	-- A move order every think, so she never stands idle (an idle unit's own attack would end the realm early).
	local targetLocation = target:GetLocation()
	local point
	if action == "close" then
		point = target:GetExtrapolatedLocation(0.5)
	else
		-- Hold: step 25 degrees around the target at her distance, the way that ends nearer our fountain, so she
		-- settles on the target's home side (not behind it or under its tower) when the hit makes her targetable.
		local here = bot:GetLocation()
		local dx, dy = here.x - targetLocation.x, here.y - targetLocation.y
		local fountain = Fu.GetTeamFountain()
		local best, bestDist = nil, nil
		for _, sign in ipairs({ 1, -1 }) do
			local angle = math.rad(25) * sign
			local candidate = Vector(
				targetLocation.x + dx * math.cos(angle) - dy * math.sin(angle),
				targetLocation.y + dx * math.sin(angle) + dy * math.cos(angle),
				here.z
			)
			local toFountain = Fu.GetLocationToLocationDistance(candidate, fountain)
			if bestDist == nil or toFountain < bestDist then
				best, bestDist = candidate, toFountain
			end
		end
		point = best
	end
	bot:Action_MoveToLocation(point)
	return false
end
-- The attack mode asks this before its own attack order (override_generic/mode_attack_generic.lua): true when the
-- realm gave the order (the hold move or the hit), or the realm cast is still going out (an attack order would
-- replace it).
bot._attackHold = function()
	local realm = bot._dwRealm
	if realm == nil or realm.why ~= "attack" or realm.released ~= nil then
		return false
	end
	local ok, order = pcall(X.ShadowRealmTick)
	if not ok then
		X.LogRealmError(order)
		return false
	end
	if order then
		return true
	end
	realm = bot._dwRealm
	-- The realm's last-tick hold (ShadowRealmRules.HoldRanOut) gave no order: the attack mode gives its own.
	return realm ~= nil and realm.released == nil and realm.ranOutAt == nil
end
-- The escape realm's hold (bot._castHoldUntil): the item think calls this in place of its own steps, so only the
-- realm tick and her spells run (X.SkillsComplement starts with the tick).
function X.CastHoldTick()
	X.SkillsComplement()
end
-- Why a realm cast never took, for the no-cast end line: stunned | silenced | hexed | channel | casting:<ability> |
-- casting | using | queued:<n> | not-castable | -. The re-send is skipped while Fu.CanNotUseAbility is true, which
-- also covers the casting / using / queued states.
function X.CastBlocker()
	if bot:IsStunned() then
		return "stunned"
	end
	if bot:IsSilenced() then
		return "silenced"
	end
	if bot:IsHexed() then
		return "hexed"
	end
	if bot:IsChanneling() then
		return "channel"
	end
	local active = bot:GetCurrentActiveAbility()
	if active ~= nil and not active:IsNull() then
		return "casting:" .. tostring(active:GetName())
	end
	if bot:IsCastingAbility() then
		return "casting"
	end
	if bot:IsUsingAbility() then
		return "using"
	end
	local queued = bot:NumQueuedActions() or 0
	if queued > 0 then
		return "queued:" .. queued
	end
	if not shadowRealmAbility:IsFullyCastable() then
		return "not-castable"
	end
	return "-"
end
-- A Lua error in the realm tick (both callers pcall it): [SHy-ERROR] once per distinct message, at most 3, and the
-- realm state is dropped so a broken hold never keeps her from attacking.
local realmErrors = {}
function X.LogRealmError(err)
	bot._dwRealm = nil
	local key = tostring(err)
	if realmErrors[key] or #realmErrors >= 3 then
		return
	end
	realmErrors[key] = true
	realmErrors[#realmErrors + 1] = key
	pcall(print, string.format("[SHy-ERROR] t=%.1f dark_willow ShadowRealmTick: %s", DotaTime(), key))
end
function X.ConsiderCurseCrown()
	if not cursedCrownAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, cursedCrownAbility:GetCastRange())
	local mpRatio = bot:GetMana() / bot:GetMaxMana()
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange + 50, true, BOT_MODE_NONE)
	local enemiesInWideRange = Fu.GetNearbyHeroes(bot, castRange + 150, true, BOT_MODE_NONE)
	local weakestEnemy = Fu.GetWeakestUnit(enemiesInRange)
	local weakestWideEnemy = Fu.GetWeakestUnit(enemiesInWideRange)
	local nearbyEnemyTowers = bot:GetNearbyTowers(900, true)
	if isInTeamFight then
		local strongestEnemy = nil
		local maxDamage = 0
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange + 100, true, BOT_MODE_NONE)
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.CanCastOnTargetAdvanced(enemy)
				and not Fu.IsDisabled(enemy)
			then
				local estimatedDamage = enemy:GetEstimatedDamageToTarget(false, bot, 3.5, DAMAGE_TYPE_ALL)
				if estimatedDamage > maxDamage then
					maxDamage = estimatedDamage
					strongestEnemy = enemy
				end
			end
		end
		if strongestEnemy ~= nil then
			return BOT_ACTION_DESIRE_HIGH, strongestEnemy
		end
	end
	if isGoingOnSomeone then
		botTarget = Fu.GetProperTarget(bot)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsDisabled(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if isRetreating then
		for _, enemy in pairs(enemiesInRange) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.CanCastOnTargetAdvanced(enemy)
				and Fu.IsInRange(bot, enemy, castRange)
				and bot:WasRecentlyDamagedByHero(enemy, 3.5)
				and bot:IsFacingLocation(enemy:GetLocation(), 45)
				and not Fu.IsDisabled(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
			then
				return BOT_ACTION_DESIRE_HIGH, enemy
			end
		end
	end
	if bot:WasRecentlyDamagedByAnyHero(2) and enemiesInRange[1] ~= nil and #enemiesInRange >= 1 then
		for _, enemy in pairs(enemiesInRange) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.CanCastOnTargetAdvanced(enemy)
				and bot:IsFacingLocation(enemy:GetLocation(), 30)
				and not Fu.IsDisabled(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
			then
				return BOT_ACTION_DESIRE_HIGH, enemy
			end
		end
	end
	if Fu.IsLaning(bot) and #nearbyEnemyTowers == 0 or DotaTime() > 12 * 60 then
		if mpRatio > 0.7 then
			if Fu.IsValidHero(weakestEnemy) and not Fu.IsDisabled(weakestEnemy) then
				return BOT_ACTION_DESIRE_HIGH, weakestEnemy
			end
		end
		if mpRatio > 0.88 then
			local nearbyEnemyCreeps = bot:GetNearbyCreeps(1200, true)
			if
				Fu.IsValidHero(weakestWideEnemy)
				and hpRatio > 0.6
				and #nearbyEnemyTowers == 0
				and (#nearbyEnemyCreeps + #enemiesInWideRange <= 5 or DotaTime() > 12 * 60)
				and not Fu.IsDisabled(weakestWideEnemy)
			then
				return BOT_ACTION_DESIRE_HIGH, weakestWideEnemy
			end
		end
		if Fu.IsValidHero(weakestEnemy) and Fu.GetHP(weakestEnemy) < 0.4 then
			return BOT_ACTION_DESIRE_HIGH, weakestEnemy
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderBedlam()
	if not bedlamAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if terrorizeAbility:IsTrained() then
		-- "Bedlam cannot be used while Terrorize is active" (datafeed). The fear time is Terrorize's value
		-- (game files 7.42: destination_status_duration 2.8/3.0/3.2); it was read from Bedlam, which has no
		-- such key, so it was 0 and this wait never applied.
		local fearDuration = terrorizeAbility:GetSpecialValueFloat("destination_status_duration")
		if DotaTime() - lastTerrorizeTime <= fearDuration then
			return BOT_ACTION_DESIRE_NONE, nil
		end
	end
	-- Bedlam has no cast range: the wisp circles 200 around her and hits within 300 (datafeed
	-- roaming_radius, attack_radius). GetProperCastRange(0) gave attack range + 200, so it was cast
	-- on heroes the wisp could not reach.
	local castRange = bedlamAbility:GetSpecialValueInt("roaming_radius")
		+ bedlamAbility:GetSpecialValueInt("attack_radius")
	if castRange <= 0 then
		castRange = 500
	end
	botTarget = Fu.GetProperTarget(bot)
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	if isInTeamFight then
		if #nearbyEnemies >= 1 then
			X.LogBedlam("fight", #nearbyEnemies)
			return BOT_ACTION_DESIRE_HIGH, bot
		end
	end
	if isGoingOnSomeone then
		if Fu.IsInRange(bot, botTarget, castRange) and Fu.IsValidTarget(botTarget) then
			X.LogBedlam("engage", #nearbyEnemies)
			return BOT_ACTION_DESIRE_HIGH, bot -- was the undefined global allyTarget; Bedlam is no-target
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- [SHy-DARK_WILLOW] bedlam why=fight|engage, at most once per 5s. since-terrorize is the time since the last
-- Terrorize order (-1 before the first one): it must be longer than the fear (about 3s).
function X.LogBedlam(why, enemyCount)
	if DotaTime() < (bot._bedlamLogAt or -999) then
		return
	end
	bot._bedlamLogAt = DotaTime() + 5
	local sinceTerrorize = -1
	if lastTerrorizeTime > 0 then
		sinceTerrorize = DotaTime() - lastTerrorizeTime
	end
	pcall(
		print,
		string.format(
			"[SHy-DARK_WILLOW] t=%.0f bedlam why=%s enemies=%d since-terrorize=%.1f",
			DotaTime(),
			why,
			enemyCount,
			sinceTerrorize
		)
	)
end
function X.ConsiderTerrorize()
	if not terrorizeAbility:IsFullyCastable() or DotaTime() - lastBedlamTime <= 5 then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, terrorizeAbility:GetCastRange())
	local radius = terrorizeAbility:GetSpecialValueInt("destination_radius")
	local enemiesInWideRange = Fu.GetNearbyHeroes(bot, castRange + 150, true, BOT_MODE_NONE)
	if isInTeamFight then
		local teamFightLocation = Fu.GetTeamFightLocation(bot)
		local nearbyAllies = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
		local disabledAllyCount = 0
		local arenaEnemyCount = 0
		local hasChronoAlly = false
		local chronoAlly = nil
		if teamFightLocation ~= nil then
			nearbyAllies = Fu.GetAlliesNearLoc(teamFightLocation, radius)
		end
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
				and enemy:HasModifier("modifier_mars_arena_of_blood")
			then
				arenaEnemyCount = arenaEnemyCount + 1
			end
		end
		if arenaEnemyCount >= 2 then
			local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
			if aoe.count >= 2 then
				return BOT_ACTION_DESIRE_HIGH, aoe.targetloc
			end
		end
		for _, ally in pairs(nearbyAllies) do
			if Fu.IsValidHero(ally) and Fu.IsDisabled(ally) and not ally:IsIllusion() then
				disabledAllyCount = disabledAllyCount + 1
			end
			if
				Fu.IsValidHero(ally)
				and Fu.IsCore(ally)
				and ally:HasModifier("modifier_faceless_void_chronosphere_freeze")
			then
				local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 400, true, BOT_MODE_NONE)
				if enemiesNearAlly ~= nil and #enemiesNearAlly >= 1 then
					hasChronoAlly = true
					chronoAlly = ally
					break
				end
			end
		end
		if chronoAlly ~= nil and hasChronoAlly then
			-- was ChronodAlly (an undefined global), a runtime error every time this case matched
			return BOT_ACTION_DESIRE_HIGH, chronoAlly:GetLocation()
		end
		if disabledAllyCount >= 2 then
			local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
			if aoe.count >= 2 then
				return BOT_ACTION_DESIRE_HIGH, aoe.targetloc
			end
		end
		-- Plain team fight: fear 3+ enemies standing in one Terrorize area (1s cast point, so
		-- predict 1s ahead). Without this the fear only went out for disabled allies, Chrono or
		-- Arena, and Bedlam took the shared cooldown first.
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius * 0.8, 1.0, 0)
		if aoe ~= nil and aoe.count ~= nil and aoe.count >= 3 then
			local realFeared = Fu.GetEnemiesNearLoc(aoe.targetloc, radius * 0.8)
			if realFeared ~= nil and #realFeared >= 3 then
				if DotaTime() >= (bot._terrorizeLogAt or -999) then
					bot._terrorizeLogAt = DotaTime() + 5
					pcall(
						print,
						string.format("[SHy-DARK_WILLOW] t=%.0f terrorize fight heroes=%d", DotaTime(), #realFeared)
					)
				end
				return BOT_ACTION_DESIRE_HIGH, aoe.targetloc
			end
		end
	end
	if isRetreating then
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		if bot:WasRecentlyDamagedByAnyHero(2.0) and #nearbyEnemies >= 2 then
			local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
			if aoe.count >= 2 then
				return BOT_ACTION_DESIRE_MODERATE, aoe.targetloc
			end
		end
	end
	-- A teleporting or channelling enemy (#48): only when the fear lands before the channel ends. Datafeed (hero
	-- 119): cast point 1.0, the wisp flies from her to the point at destination_travel_speed 2000, no other delay.
	-- TP scroll channel 3.0s (7.42 items.txt). The old branch also aimed at a 2-hero spot that need not hold
	-- the teleporter, and took enemies 150 past cast range.
	local castPoint = terrorizeAbility:GetCastPoint()
	local travelSpeed = terrorizeAbility:GetSpecialValueInt("destination_travel_speed")
	for _, enemy in pairs(enemiesInWideRange) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and (enemy:IsChanneling() or enemy:HasModifier("modifier_teleporting"))
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Fu.CanCastOnTargetAdvanced(enemy)
		then
			local location = enemy:GetLocation()
			local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius * 0.8, 0, 0)
			if
				aoe ~= nil
				and aoe.count ~= nil
				and aoe.count >= 2
				and Fu.GetLocationToLocationDistance(aoe.targetloc, location) <= radius * 0.8
			then
				location = aoe.targetloc
			end
			local distance = GetUnitToLocationDistance(bot, location)
			if distance <= castRange then
				local left, src, channel = X.EnemyChannelLeft(enemy)
				local arrive = InterruptRules.ArrivalTime(castPoint, distance, travelSpeed, 0)
				if InterruptRules.LandsBeforeChannelEnds(arrive, left) then
					X.LogTerrorize("interrupt", enemy, arrive, left, src, channel)
					-- arrive has no turning time; the fear lasts 2.8s+, so look 0.5s after the landing.
					X.StartInterruptProbe("terrorize", enemy, arrive + 0.5)
					return BOT_ACTION_DESIRE_HIGH, location
				end
				-- src=unknown: the channel time could not be read from the enemy's ability (bot API check).
				X.LogTerrorize(src == "unknown" and "unreadable" or "too-late", enemy, arrive, left, src, channel)
			end
		end
	end
	local nearbyAllies = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
	for _, ally in pairs(nearbyAllies) do
		-- was "valid and retreating OR retreating and hurt and core and hit": the first half alone matched, so
		-- any retreating ally (even at full HP) drew the fear. Now a hurt core that is being hit (#48).
		if
			Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and Fu.IsRetreating(ally)
			and Fu.GetHP(ally) < 0.4
			and Fu.IsCore(ally)
			and ally:WasRecentlyDamagedByAnyHero(2)
		then
			local aoe = bot:FindAoELocation(true, true, ally:GetLocation(), castRange, radius, 0, 0)
			if aoe.count >= 2 and GetUnitToLocationDistance(bot, aoe.targetloc) <= castRange then
				X.LogTerrorize("save-ally", ally, 0, Fu.GetHP(ally), "ally")
				return BOT_ACTION_DESIRE_HIGH, aoe.targetloc
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- [SHy-DARK_WILLOW] terrorize why=interrupt ... / terrorize-skip why=too-late|unreadable ... / terrorize why=save-ally,
-- each at most once per 3s. arrive: seconds until the fear lands; left: channel time left; margin = left - arrive.
local terrorizeLogAt = {}
function X.LogTerrorize(why, unit, arrive, left, src, channel)
	if DotaTime() < (terrorizeLogAt[why] or -999) then
		return
	end
	terrorizeLogAt[why] = DotaTime() + 3
	if why == "save-ally" then
		pcall(
			print,
			string.format(
				"[SHy-DARK_WILLOW] t=%.0f terrorize why=save-ally ally=%s hp=%.2f",
				DotaTime(),
				unit:GetUnitName(),
				left
			)
		)
		return
	end
	local what = "terrorize"
	if why ~= "interrupt" then
		what = "terrorize-skip"
	end
	pcall(
		print,
		string.format(
			"[SHy-DARK_WILLOW] t=%.0f %s why=%s target=%s channel=%s arrive=%.2f left=%.2f margin=%.2f src=%s",
			DotaTime(),
			what,
			why,
			unit:GetUnitName(),
			tostring(channel or "-"),
			arrive,
			left,
			left - arrive,
			src
		)
	)
end
return X
