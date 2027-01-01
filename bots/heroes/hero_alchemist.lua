-- Alchemist: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local ConcoctionRules = require(GetScriptDirectory() .. "/lib/systems/concoction_rules")
local EnemySpells = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
-- #34, game 067: probe whether the cast callback reports enemy casts of the escapes and disables read below.
EnemySpells.InstallCastProbe(ConcoctionRules.ESCAPE_NAMES)
EnemySpells.InstallCastProbe(ConcoctionRules.DISABLE_NAMES)
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 10, 0 } }
local tAllAbilityBuildList = { { 2, 1, 1, 2, 1, 6, 1, 2, 2, 3, 6, 3, 3, 3, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 17,053 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_double_branches",
	"item_magic_wand",
	"item_soul_ring",
	"item_phase_boots",
	"item_radiance",
	"item_blink",
	"item_black_king_bar",
	"item_assault",
	"item_abyssal_blade",
	"item_swift_blink",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 7,713 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_double_branches",
	"item_soul_ring",
	"item_phase_boots",
	"item_radiance",
	"item_blink",
	"item_travel_boots",
	"item_black_king_bar",
	"item_assault",
	"item_swift_blink",
	"item_moon_shard",
	"item_sange_and_yasha",
	"item_aghanims_shard",
	"item_ultimate_scepter_2",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 3,876 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_branches",
	"item_soul_ring",
	"item_ultimate_scepter",
	"item_phase_boots",
	"item_blink",
	"item_black_king_bar",
	"item_basher",
	"item_moon_shard",
	"item_abyssal_blade",
	"item_orchid",
	"item_aghanims_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 2,425 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_gauntlets",
	"item_quelling_blade",
	"item_branches",
	"item_soul_ring",
	"item_ultimate_scepter",
	"item_phase_boots",
	"item_blink",
	"item_black_king_bar",
	"item_basher",
	"item_moon_shard",
	"item_abyssal_blade",
	"item_aghanims_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 9,305 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_double_branches",
	"item_magic_wand",
	"item_soul_ring",
	"item_phase_boots",
	"item_radiance",
	"item_blink",
	"item_black_king_bar",
	"item_assault",
	"item_armlet",
	"item_swift_blink",
	"item_berserkers_sabatons",
	"item_heart",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = {
	"item_assault",
	"item_magic_wand",
	"item_abyssal_blade",
	"item_quelling_blade",
	"item_assault",
	"item_ancient_janggo",
	"item_assault",
	"item_soul_ring",
}
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(minionUnit)
	if Minion.IsValidUnit(minionUnit) then
		if Fu.IsValidHero(minionUnit) and minionUnit:IsIllusion() then
			Minion.IllusionThink(minionUnit)
		end
	end
end
local acidSprayAbility = SafeAbility(bot:GetAbilityByName("alchemist_acid_spray"), "alchemist_acid_spray", "alchemist")
local unstableConcoctionAbility =
	SafeAbility(bot:GetAbilityByName("alchemist_unstable_concoction"), "alchemist_unstable_concoction", "alchemist")
local unstableConcoctionThrowAbility = SafeAbility(
	bot:GetAbilityByName("alchemist_unstable_concoction_throw"),
	"alchemist_unstable_concoction_throw",
	"alchemist"
)
local chemicalRageAbility =
	SafeAbility(bot:GetAbilityByName("alchemist_chemical_rage"), "alchemist_chemical_rage", "alchemist")
local berserkPotionAbility =
	SafeAbility(bot:GetAbilityByName("alchemist_berserk_potion"), "alchemist_berserk_potion", "alchemist")
local acidSprayDesire, acidSprayLocation, acidSprayWhy, acidSprayCount
local unstableConcoctionDesire, unstableConcoctionTarget, unstableConcoctionWhy
local unstableConcoctionThrowDesire, unstableConcoctionThrowTarget, unstableConcoctionThrowWhy
local berserkPotionDesire, berserkPotionTarget
local chemicalRageDesire
local retreatThrowDelay = 2
local fullBrewThrowDelay = 4.25
local concoctionStartTime = 0
-- Brew state (#34), reset at every brew start.
local brewTarget = nil -- the hero the brew was started for
local brewWhy = "none" -- the start rule that fired
local brewSeen = false -- the throw ability was seen in the slot since the start: he really is brewing
local brewSeenAt = 0 -- seconds brewed when it was last seen there
local lastThrowWhy, lastThrowBrewed = "none", 0 -- the last throw order of this brew
local lastGateWhy, lastGateBrewed = "none", 0 -- the last time the ability gate was closed during this brew
local brewDisabled = false -- the gate was closed by a stun, silence or hex during this brew (game 057)
local brewLateGate = 0 -- seconds the gate was closed from the full-brew throw time (4.25s) on
local brewGateCast = "-" -- the other cast or queued order that closed the gate last
local brewLastThinkAt, brewThinkDt, brewMaxGap = 0, 0, 0 -- seconds between brew tracker runs
local brewThreatKind = "-" -- what the stun-threat throw reacted to
local hpMarkHp, hpMarkAt = 0, -999 -- his HP at most 1s ago, for the HP-drop threat
local gapSampleUnit, gapSampleDist, gapSampleAt = nil, 0, 0 -- distance sample of the nearest throw target
local runnerSampleDist, runnerSampleAt = 0, -1 -- distance sample of the brew target (runner throw), -1: none yet
local brewTargetDist = -1 -- distance of the brew target the last time it was seen in this brew (brew-end tgtDist=)
local brewGateTotal = 0 -- seconds the ability gate was closed in this brew (brew-end gateTotal=)
local throwOrderUnit, throwOrderAt = nil, 0 -- the hero of the current throw order and when it was first ordered
local brewHelp = nil -- { kind=, target= }: this brew helps the allies finish a hero (FinishingCase), else nil
local pendingHelp = nil -- set by FinishingCase for the start that returns why=help
local lastFinishCheck = nil -- the last FinishHitStopsBrew read, for the start line
local helpStun = nil -- the stun of the last help-early throw, for its log line
local brewLostAt = -1 -- seconds brewed when the brew target was first seen dead or out of sight, -1: not lost
local brewRisk = nil -- the disable-risk throw's cause once it fired in this brew (latched: the order repeats)
local brewChaseGateLogged = false -- the chase-gate line printed in this brew
local brewDisableNoneLogged = false -- the disable-none line printed in this brew
local retreatWantedAt = nil -- DotaTime() the retreat mode last wanted him out (ConcoctionRules.RetreatHeld)
local botTarget
local isEngaging
local isRetreating
local brewRetreating
local isAttacking
local hpRatio
-- Damage of a concoction thrown after `brewed` seconds. Game data (7.42 npc_abilities.txt,
-- alchemist_unstable_concoction): min_damage 0, max_damage 150/220/290/360 at brew_time 5.0; the datafeed
-- text says "the longer the concoction brews, the more damage it deals and the longer the stun". The data
-- gives only the two ends: a straight line between them is assumed, so callers keep a margin.
function X.ConcoctionDamageAt(maxDamage, brewed, brewTime)
	if brewTime == nil or brewTime <= 0 then
		return maxDamage
	end
	return maxDamage * math.max(0, math.min(1, brewed / brewTime))
end
-- Distance between a runner and its chaser after `seconds`: it only grows when the runner is the faster one.
function X.ConcoctionGapAfter(distance, runnerSpeed, chaserSpeed, seconds)
	return distance + math.max(0, runnerSpeed - chaserSpeed) * seconds
end
-- Seconds until a target at `distance` leaves the throw range, at `rate` units per second (positive: the gap
-- grows). 0 when it is already out, math.huge when the gap is not growing.
function X.ConcoctionSecondsInRange(distance, rate, castRange)
	if distance >= castRange then
		return 0
	end
	if rate <= 0 then
		return math.huge
	end
	return (castRange - distance) / rate
end
-- #34, game 057: a disable while he holds the brew keeps him from throwing it, and it then blows up on him.
-- Game 057, 52:47: Puck blinked onto him 1s into a brew and cast Waning Rift on him (7.42 npc_heroes:
-- puck_waning_rift silence_duration 2.0/2.5/3.0/3.5, +1.25 talent); he was disabled from then to the explosion.
-- Returns what makes a disable likely now, or nil. `threat`: projectile (a stun projectile is on its way),
-- afterDisable (he was stunned, silenced or hexed earlier in this brew: a chained disable is likely), enemyCast
-- (an enemy within 600 is casting at him), hpLost (share of his max HP lost within the last second).
-- The brew time floors keep a throw worth its cooldown: game data (7.42 npc_heroes, alchemist_unstable_concoction)
-- min_stun 0.25, max_stun 1.7/2.2/2.7/3.2 at brew_time 5.0 (the throw's own block lists 1.75/2.25/2.75/3.25);
-- assuming a straight line, 1.5s brewed is 30% of max_damage and a 0.7-1.1s stun.
function X.ConcoctionThreat(brewed, threat)
	if threat == nil then
		return nil
	end
	if threat.projectile and brewed >= 0.3 then
		return "projectile"
	end
	if threat.afterDisable and brewed >= 1.0 then
		return "after-disable"
	end
	if threat.enemyCast and brewed >= 1.5 then
		return "enemy-cast"
	end
	if (threat.hpLost or 0) >= 0.25 and brewed >= 1.5 then
		return "hp-drop"
	end
	return nil
end
-- Gate reasons a throw order may override while brewing: another cast in its cast point or a queued order.
-- Not a channel (it may be an escape Town Portal), stun, silence, hex or invulnerability.
local softGateReasons = { casting = true, queued = true }
function X.ConcoctionGateSoft(reason)
	return softGateReasons[reason] == true
end
-- #34, game 057: his other casts are held while a brew is in hand, so none of them is in its cast point when
-- the throw is due. Acid Spray and Berserk Potion (7.42 npc_heroes: AbilityCastPoint 0.1 and 0.2) wait for the
-- whole brew; Chemical Rage (cast point 0.0, 0.35s transformation, datafeed transformation_time) only from 3.0s
-- brewed, ahead of the 4.25s throws.
function X.ConcoctionHoldsCast(castName, brewing, brewed)
	if not brewing then
		return false
	end
	if castName == "chemical_rage" then
		return brewed >= 3.0
	end
	return true
end
-- #34, game 063: a kill brew is not started when its damage is lethal within KILL_BREW_MIN_SECONDS of brewing,
-- or when his own attacks kill the target within KILL_BREW_ATTACK_SECONDS (attackKillSeconds: nil when it is
-- out of his attack range). A target that dies in the throw's cast point leaves the brew on him (3721: Lina at
-- 8%, thrown at 0.3s, she died before it went out and it blew up 5s later).
X.KILL_BREW_MIN_SECONDS = 0.5
X.KILL_BREW_ATTACK_SECONDS = 1.0
-- (f) target-lost throws: the share of the throw range a target must be within before X.TARGET_LOST_ANY_AFTER
-- seconds brewed, and the seconds after which a throw order whose cast has not gone out may take another hero.
X.TARGET_LOST_INNER = 0.9
X.TARGET_LOST_ANY_AFTER = 3.0
X.THROW_REPICK_AFTER = 0.4
function X.ConcoctionKillTooEasy(lethalAfter, attackKillSeconds)
	return lethalAfter <= X.KILL_BREW_MIN_SECONDS
		or attackKillSeconds ~= nil and attackKillSeconds <= X.KILL_BREW_ATTACK_SECONDS
end
-- #34, game 063: no kill or engage brew while the retreat mode wants him out (desire 0.5 or more, or its run
-- lines 374 / 383: Retreat.ShouldRun), read from mode_retreat_generic.lua's bot._retreatDesireNow /
-- bot._retreatLineNow, published at most 0.5s ago. t=2060: an engage brew started in another mode while
-- retreat said 1.10 (line 383); he then blinked away and it blew up on him.
function X.ConcoctionRetreatWanted(desire, line, age)
	if desire == nil or age == nil or age > 0.5 then
		return false
	end
	return desire >= 0.5 or line == 374 or line == 383
end
-- Game data: brew_explosion 5.5 on the brew ability (the hidden throw ability's own block still lists 7.0);
-- 5.5 is the deadline used, since it is safe under either value.
local function ConcoctionExplodeAt()
	local explodeAt = unstableConcoctionAbility:GetSpecialValueFloat("brew_explosion")
	if explodeAt == nil or explodeAt <= 0 or explodeAt > 5.5 then
		explodeAt = 5.5
	end
	return explodeAt
end
-- Game data: brew_time 5.0, the brew time that gives max_damage and max_stun.
local function ConcoctionBrewTime()
	local brewTime = unstableConcoctionAbility:GetSpecialValueFloat("brew_time")
	if brewTime == nil or brewTime <= 0 then
		brewTime = 5.0
	end
	return brewTime
end
-- A unit the throw can be ordered on: visible, not magic immune (game data: SpellImmunityType ENEMIES_NO),
-- not invulnerable. Illusions count: the throw's target type is HERO and the explosion is AoE.
-- #34, game 069 t=2697: nor a hero inside an escape (EnemySpells.EscapeActive: Shadow Realm read invuln=false but
-- made Dark Willow untargetable for 5s). [SHy-ALCHEMIST] throw-skip why=escape-active target= escape= how=, every 5s.
local function EscapeBuffOn(unit)
	local now = DotaTime()
	local spell, how = EnemySpells.EscapeActive(unit, unit:GetUnitName(), now)
	if spell ~= nil and now >= (bot._alchEscapeActiveLogAt or -999) then
		bot._alchEscapeActiveLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f throw-skip why=escape-active target=%s escape=%s how=%s",
				now,
				unit:GetUnitName(),
				spell,
				how
			)
		)
	end
	return spell ~= nil, spell, how
end
local function CanHitWithThrow(unit)
	return Fu.IsValidHero(unit)
		and unit:CanBeSeen()
		and not unit:IsMagicImmune()
		and not unit:IsInvulnerable()
		and not EscapeBuffOn(unit)
end
-- The nearest real hero and the nearest suspected illusion within `range` that the throw can hit.
local function NearestThrowTargets(range)
	local nearest, nearestDist = nil, range
	local nearestIllusion, illusionDist = nil, range
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, math.min(range, 1600), true, BOT_MODE_NONE) or {}) do
		if CanHitWithThrow(enemyHero) then
			local distance = GetUnitToUnitDistance(bot, enemyHero)
			if Fu.IsSuspiciousIllusion(enemyHero) then
				if distance <= illusionDist then
					nearestIllusion, illusionDist = enemyHero, distance
				end
			elseif distance <= nearestDist then
				nearest, nearestDist = enemyHero, distance
			end
		end
	end
	return nearest, nearestDist, nearestIllusion, illusionDist
end
-- The nearest hero of a list that a normal (not forced) throw takes: a real hero without a spell-reflecting or
-- similar modifier (Fu.CanCastOnNonMagicImmune).
local function NearestCastable(enemyHeroes)
	local nearest, nearestDist = nil, 99999
	for _, enemyHero in pairs(enemyHeroes or {}) do
		if Fu.IsValidHero(enemyHero) and Fu.CanCastOnNonMagicImmune(enemyHero) then
			local distance = GetUnitToUnitDistance(bot, enemyHero)
			if distance < nearestDist then
				nearest, nearestDist = enemyHero, distance
			end
		end
	end
	return nearest, nearestDist
end
-- Will this enemy still be inside the throw range (with a 75 margin) after `seconds` of brewing?
-- botIsRunner: he runs and it chases (the retreat case); otherwise it runs and he follows. His speed counts
-- the brew's bonus (game data: move_speed +4/8/12/16% while brewing).
local function WillStayInThrowRange(enemyHero, seconds, castRange, botIsRunner)
	local distance = GetUnitToUnitDistance(bot, enemyHero)
	local brewSpeedBonus = unstableConcoctionAbility:GetSpecialValueInt("move_speed") or 0
	local ownSpeed = bot:GetCurrentMovementSpeed() * (1 + brewSpeedBonus / 100)
	local enemySpeed = enemyHero:GetCurrentMovementSpeed()
	local gap = distance
	if botIsRunner then
		gap = X.ConcoctionGapAfter(distance, ownSpeed, enemySpeed, seconds)
	elseif Fu.IsRunning(enemyHero) and not enemyHero:IsFacingLocation(bot:GetLocation(), 90) then
		gap = X.ConcoctionGapAfter(distance, enemySpeed, ownSpeed, seconds)
	end
	return gap <= castRange - 75, gap
end
local function UnitNameOrNone(unit)
	if unit == nil or unit:IsNull() then
		return "none"
	end
	return unit:GetUnitName()
end
-- Why Fu.CanNotUseAbility closed the gate, for the brew's end line.
local function AbilityGateReason()
	if bot:IsStunned() then
		return "stunned"
	elseif bot:IsSilenced() then
		return "silenced"
	elseif bot:IsHexed() then
		return "hexed"
	elseif bot:IsNightmared() or bot:IsInvulnerable() then
		return "other"
	elseif bot:IsChanneling() then
		return "channeling"
	elseif bot:IsUsingAbility() or bot:IsCastingAbility() then
		return "casting"
	elseif Fu.HasQueuedAction(bot) then
		return "queued"
	end
	return "other"
end
-- The throw he ordered is in its cast point (game data: AbilityCastPoint 0.2): a new order would restart it.
-- When the active ability can't be read, any cast after a throw order in this brew counts as the throw (he
-- may have turned or walked first), which is how the gate behaved before.
local function IsThrowInProgress()
	local activeAbility = bot:GetCurrentActiveAbility()
	if activeAbility ~= nil and not activeAbility:IsNull() then
		return activeAbility:GetName() == "alchemist_unstable_concoction_throw"
	end
	return lastThrowWhy ~= "none"
end
-- Notes a closed gate during a brew for the brew's end line (#34, game 057: the line only named the last
-- reason, which on most brews was the throw's own cast point).
local function NoteBrewGate(reason, brewed)
	lastGateWhy, lastGateBrewed = reason, brewed
	if reason == "stunned" or reason == "silenced" or reason == "hexed" then
		brewDisabled = true
	end
	brewGateTotal = brewGateTotal + brewThinkDt
	if brewed >= fullBrewThrowDelay then
		brewLateGate = brewLateGate + brewThinkDt
	end
	if reason == "casting" then
		local activeAbility = bot:GetCurrentActiveAbility()
		if activeAbility ~= nil and not activeAbility:IsNull() then
			brewGateCast = activeAbility:GetName()
		end
	elseif reason == "queued" then
		brewGateCast = "queued:" .. tostring(bot:GetQueuedActionType(0))
	end
end
-- What makes a disable likely now (see X.ConcoctionThreat).
local function ReadBrewThreat()
	local now = DotaTime()
	local hp = bot:GetHealth()
	local hpLost = 0
	if now - hpMarkAt > 1.0 then
		hpMarkHp, hpMarkAt = hp, now
	else
		hpLost = (hpMarkHp - hp) / math.max(1, bot:GetMaxHealth())
	end
	return {
		projectile = Fu.IsStunProjectileIncoming(bot, 1000),
		afterDisable = brewDisabled,
		enemyCast = Fu.IsWillBeCastUnitTargetSpell(bot, 600) or Fu.IsWillBeCastPointSpell(bot, 600),
		hpLost = hpLost,
	}
end
-- The hero the brew was started for is dead or out of sight.
local function BrewTargetLost()
	return brewTarget == nil or brewTarget:IsNull() or not brewTarget:IsAlive() or not brewTarget:CanBeSeen()
end
-- Does the retreat mode want him out (X.ConcoctionRetreatWanted)? Returns the flag, the desire and the line.
local function RetreatWanted()
	local desire, line = bot._retreatDesireNow, bot._retreatLineNow
	local at = bot._retreatDesireAt
	local wanted = X.ConcoctionRetreatWanted(desire, line, at ~= nil and DotaTime() - at or nil)
	return wanted, desire or 0, line or 0
end
-- The bot API reads an enemy hero's ability cooldowns as 0 (game 067: no enemy-spell-cd line in 68 minutes, Vendetta
-- read ready 4s after a cast; docs/BOT_API_RUNTIME.md), and item cooldowns read nothing either (game 068). Evidence
-- lines (kept: a game where one prints shows the API changed), each
-- at most every 30s per hero:
--   [SHy-ALCHEMIST] enemy-spell-cd hero= spell= cd= level= item=   a listed spell or item read on cooldown (cd= above 0
--                                                                 proves the API shows that cooldown)
--   [SHy-ALCHEMIST] enemy-spell-read error= hero=                  the read failed
local spellReadLogAt = {}
local function LogSpellRead(key, line)
	if DotaTime() < (spellReadLogAt[key] or -999) then
		return
	end
	spellReadLogAt[key] = DotaTime() + 30
	pcall(print, line)
end
-- The spells and items of an enemy hero that are in `names` (a ConcoctionRules name set) and that it could cast as far
-- as the API shows (ConcoctionRules.SpellReady: learned, enough mana, not read on cooldown), in slot order, each as
-- { name=, state=, entry= }: state from EnemySpells (ready: seen used and its cooldown passed since; cooldown: seen
-- used, not passed; unknown: never seen used), entry the sighting (nil when never seen). Ability slots 0-9 (basic,
-- ultimate, shard / scepter and invoked spells; not a hidden one, e.g. the other stance of Kez) and item slots 0-5. In
-- pcall: a handle that went out of sight may refuse a call. includeAll: also the learned ones the API shows as not
-- castable (apiReady=false: not enough mana, or read on cooldown), for the disable-none line.
local function ListedSpellsOf(enemyHero, names, includeAll)
	local ok, found = pcall(function()
		local list = {}
		local mana = enemyHero:GetMana()
		local heroName = enemyHero:GetUnitName()
		local now = DotaTime()
		local function check(name, level, cooldownLeft, manaCost, isItem)
			if not names[name] then
				return
			end
			if (level or 0) > 0 and (cooldownLeft or 0) > 0 then
				LogSpellRead(
					heroName .. (isItem and "/item-cd" or "/cd"),
					string.format(
						"[SHy-ALCHEMIST] t=%.0f enemy-spell-cd hero=%s spell=%s cd=%.1f level=%d item=%s",
						now,
						heroName,
						name,
						cooldownLeft,
						level,
						tostring(isItem == true)
					)
				)
			end
			local apiReady = ConcoctionRules.SpellReady(level, cooldownLeft, manaCost, mana)
			if apiReady or (includeAll and (level or 0) > 0) then
				local state, entry = EnemySpells.State(heroName, name, now)
				list[#list + 1] =
					{ name = name, state = state, entry = entry, apiReady = apiReady, mana = mana, cost = manaCost }
			end
		end
		for slot = 0, 9 do
			local ability = enemyHero:GetAbilityInSlot(slot)
			if ability ~= nil and not ability:IsNull() and not ability:IsHidden() then
				-- No cooldown read on an enemy handle (it reads 0, and the engine refuses it: "called on an ability
				-- that is not a teammate", #348); EnemySpells.State below carries the cooldown.
				check(ability:GetName(), ability:GetLevel(), 0, ability:GetManaCost())
			end
		end
		for slot = 0, 5 do
			local item = enemyHero:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() then
				check(item:GetName(), 1, 0, item:GetManaCost(), true)
			end
		end
		return list
	end)
	if ok then
		return found
	end
	LogSpellRead(
		"error",
		string.format(
			"[SHy-ALCHEMIST] t=%.0f enemy-spell-read error=%s hero=%s",
			DotaTime(),
			tostring(found),
			UnitNameOrNone(enemyHero)
		)
	)
	return {}
end
-- The escape a brew start goes ahead with, for the start line (escape=): the first listed one as name:state
-- (unknown: never seen used; cooldown: seen used within its cooldown), or "none".
local function EscapeNote(enemyHero)
	local list = Fu.IsValidHero(enemyHero) and ListedSpellsOf(enemyHero, ConcoctionRules.ESCAPE_NAMES) or {}
	if list[1] == nil then
		return "none"
	end
	return list[1].name .. ":" .. list[1].state
end
-- An enemy hero that can't cast now (stunned, hexed, nightmared or silenced). Not Fu.IsDisabled: a root does not
-- stop Skeleton Walk, Vendetta or a stun.
local function EnemyLocked(enemyHero)
	return enemyHero:IsStunned() or enemyHero:IsHexed() or enemyHero:IsNightmared() or enemyHero:IsSilenced()
end
-- #34 (games 065, 067): a disable of an enemy hero that counts as a risk now (ConcoctionRules.DisableCounts: ready
-- within its risk range, or unknown and that hero within 600 or facing him). Returns the spell name, the hero, the
-- state and the distance, or nil; when nil, also the nearest learned disable that did not count (for the disable-none
-- line): { spell=, hero=, distance=, facing=, range= }.
local function NearDisableReady()
	local botLocation = bot:GetLocation()
	local nearestMiss = nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, ConcoctionRules.DISABLE_RISK_FAR, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) and not EnemyLocked(enemyHero) then
			local distance = GetUnitToUnitDistance(bot, enemyHero)
			local facing = enemyHero:IsFacingLocation(botLocation, 30)
			for _, spell in ipairs(ListedSpellsOf(enemyHero, ConcoctionRules.DISABLE_NAMES, true)) do
				local range = ConcoctionRules.DisableRiskRange(spell.name)
				if spell.apiReady and ConcoctionRules.DisableCounts(spell.state, distance, facing, range) then
					return spell.name, enemyHero, spell.state, distance, nil
				end
				if nearestMiss == nil or distance < nearestMiss.distance then
					nearestMiss =
						{ spell = spell, hero = enemyHero, distance = distance, facing = facing, range = range }
				end
			end
		end
	end
	return nil, nil, nil, nil, nearestMiss
end
-- #34, game 067: what the team has seen of the enemy heroes' escapes and disables
-- (bots/lib/systems/enemy_spell_tracker.lua): the real enemy heroes in sight, at most every 0.1s. [SHy-ENEMYCD] seen
-- hero= spell= via= on each new sighting. #34, game 068 t=2200: only the heroes within his own 1600 were read, so a
-- Skeleton Walk Zeus saw (t=2189) was missed: every enemy hero the team sees now.
local enemySpellsObserveAt = -999
local function ObserveEnemySpells()
	if DotaTime() - enemySpellsObserveAt < 0.1 then
		return
	end
	enemySpellsObserveAt = DotaTime()
	local seen = {}
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			seen[#seen + 1] = enemyHero
		end
	end
	EnemySpells.Observe((string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")), seen)
end
-- Runs every think, above the ability gate: the explosion on himself stuns him, so code below the gate never
-- sees a brew end. Returns whether he is brewing and the seconds brewed. When a brew ends it prints one line:
--   [SHy-ALCHEMIST] concoction brew-end outcome=thrown|self-explode|died|unknown ...
-- self-explode: still brewing at the deadline, or it ended around the deadline with no throw order in this
-- brew (only this file orders the throw), or he is stunned when the end is seen. thrown: a throw was ordered
-- and the brew ended before the deadline. died: he is dead, or this function did not run for over 5s (it does
-- not run while he is dead; game 057, 34:06: a brew seen at 1.0s ended "unknown" 66s later, after his death).
-- unknown: anything else (this function did not run around the end because the usage file returned before the
-- hero script, and an order was pending). stunned= is read after the end, so on a self-explode it is mostly the
-- explosion's own stun; gate= is the last closed gate, lateGate= the seconds it was closed from 4.25s brewed on,
-- cast= the other cast or queued order seen at the gate, maxGap= the longest pause between runs of this function.
function X.TrackConcoctionBrew()
	local now = DotaTime()
	local brewed = now - concoctionStartTime
	local explodeAt = ConcoctionExplodeAt()
	-- While brewing the throw ability takes the brew's slot (datafeed note: "While brewing, this ability is
	-- replaced by Unstable Concoction Throw") and is hidden otherwise. The time bound keeps a wrong hidden
	-- state from reading as an endless brew; a cast range of 0 is the nil-ability proxy.
	local brewing = brewed >= 0
		and brewed <= explodeAt + 0.3
		and bot:IsAlive()
		and unstableConcoctionThrowAbility:GetCastRange() > 0
		and not unstableConcoctionThrowAbility:IsHidden()
	if brewing then
		if brewSeen then
			brewThinkDt = math.min(0.5, now - brewLastThinkAt)
			brewMaxGap = math.max(brewMaxGap, now - brewLastThinkAt)
		else
			brewThinkDt = 0
		end
		brewLastThinkAt = now
		brewSeen = true
		brewSeenAt = brewed
		-- Read by ability_item_usage_generic.lua: no retreat blink while a brew is in hand and a hero is in throw
		-- range (game 063, 34:20: the blink at 0.7s brewed carried it away from every target). With nobody in range
		-- the brew blows up on him anyway, so the blink is free. Refreshed every run, so it lapses by itself.
		local inRange, _, inRangeIllusion = NearestThrowTargets(unstableConcoctionThrowAbility:GetCastRange())
		bot._alchBrewingUntil = (inRange ~= nil or inRangeIllusion ~= nil) and now + 0.3 or nil
		-- #34, game 065 t=445: a retreat Town Portal started with the brew in hand (gate=channeling cast=item_tpscroll)
		-- and the brew blew up on him at 5.5s, which also ends the channel. No TP while brewing: read by the TP rule's
		-- wrapper in ability_item_usage_generic.lua (bot._noTpUntil); refreshed every run, so it lapses 0.3s after
		-- the throw or the explosion.
		bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 0.3)
		-- The brew target's distance while it is seen (brew-end tgtDist=).
		if not BrewTargetLost() then
			brewTargetDist = GetUnitToUnitDistance(bot, brewTarget)
		end
		-- #34, game 064: once per brew, the moment the brew target is gone and who is left for it:
		--   [SHy-ALCHEMIST] concoction target-lost brewed= target= nearest= nearestDist= plan=throw|chase|none
		--   retreating=
		-- throw: a hero within the throw range (the target-lost throw takes it); chase: within 1600 (keep-range walks
		-- to it); none: nobody in sight, or (game 067 t=1346) he is retreating, when keep-range does not walk him: the
		-- brew blows up on him unless a hero comes into range. retreating= reads his mode now (ReadContext has not
		-- run yet in this think) or the last think's retreat state.
		if brewLostAt < 0 and BrewTargetLost() then
			brewLostAt = brewed
			-- The keep-range line of the next think prints at once (game 065 t=1203: the first one came 0.8s later).
			bot._alchKeepLogAt = nil
			pcall(function()
				local castRange = unstableConcoctionThrowAbility:GetCastRange()
				local nearest, nearestDist = NearestThrowTargets(1600)
				local retreating = brewRetreating == true or bot:GetActiveMode() == BOT_MODE_RETREAT
				local plan = "chase"
				if nearest == nil then
					plan = "none"
				elseif nearestDist <= castRange then
					plan = "throw"
				elseif retreating then
					plan = "none"
				end
				print(
					string.format(
						"[SHy-ALCHEMIST] t=%.0f concoction target-lost brewed=%.1fs target=%s nearest=%s nearestDist=%.0f"
							.. " plan=%s mode=%s retreating=%s",
						DotaTime(),
						brewed,
						UnitNameOrNone(brewTarget),
						UnitNameOrNone(nearest),
						nearest ~= nil and nearestDist or -1,
						plan,
						tostring(bot:GetActiveMode()),
						tostring(retreating)
					)
				)
			end)
		end
		return true, brewed
	end
	bot._alchBrewingUntil = nil
	bot._alchChaseUntil = nil
	if brewSeen then
		brewSeen = false
		local outcome = "unknown"
		local throwOrdered = lastThrowWhy ~= "none"
		if not bot:IsAlive() then
			outcome = "died"
		elseif brewSeenAt >= explodeAt - 0.07 then
			outcome = "self-explode"
		elseif brewed - brewSeenAt > 5 then
			outcome = "died"
		elseif brewed < explodeAt - 0.07 then
			if throwOrdered then
				outcome = "thrown"
			end
		elseif not throwOrdered and brewed <= explodeAt + 5 then
			outcome = "self-explode"
		elseif bot:IsStunned() then
			outcome = "self-explode"
		end
		pcall(function()
			local nearest, nearestDist = NearestThrowTargets(1600)
			print(string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction brew-end outcome=%s brewed=%.1fs seen=%.1fs rule=%s target=%s"
					.. " lastThrow=%s@%.1f gate=%s@%.1f nearest=%s nearestDist=%.0f mode=%s stunned=%s"
					.. " lateGate=%.1fs cast=%s maxGap=%.1fs targetLost=%s lostAt=%.1fs lineDelay=%.1fs tgtDist=%.0f"
					.. " gateTotal=%.1fs",
				DotaTime(),
				outcome,
				-- A died brew prints at his respawn: brewed= is the time last seen brewing, lineDelay= the rest.
				outcome == "died" and brewSeenAt or brewed,
				brewSeenAt,
				brewWhy,
				UnitNameOrNone(brewTarget),
				lastThrowWhy,
				lastThrowBrewed,
				lastGateWhy,
				lastGateBrewed,
				UnitNameOrNone(nearest),
				nearest ~= nil and nearestDist or -1,
				tostring(bot:GetActiveMode()),
				tostring(bot:IsStunned()),
				brewLateGate,
				brewGateCast,
				brewMaxGap,
				tostring(BrewTargetLost()),
				brewLostAt,
				brewed - brewSeenAt,
				brewTargetDist,
				brewGateTotal
			))
		end)
	end
	return false, brewed
end
-- One line per throw order (the order repeats while it is not carried out, so 1s per reason). threat= names
-- what the stun-threat or disable-risk throw reacted to; gate= is "open", or the cast, queued order or channel the throw replaces.
function X.LogConcoctionThrow(why, target, brewed, gate)
	if bot._alchThrowLogWhy == why and DotaTime() < (bot._alchThrowLogAt or -999) then
		return
	end
	bot._alchThrowLogWhy = why
	bot._alchThrowLogAt = DotaTime() + 1
	pcall(function()
		print(
			string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction throw why=%s target=%s dist=%.0f brewed=%.1fs illusion=%s"
					.. " threat=%s gate=%s stun=%s",
				DotaTime(),
				why,
				UnitNameOrNone(target),
				GetUnitToUnitDistance(bot, target),
				brewed,
				tostring(Fu.IsSuspiciousIllusion(target)),
				why == "stun-threat" and brewThreatKind or why == "disable-risk" and (brewRisk or "-") or "-",
				gate or "open",
				why == "help-early" and helpStun ~= nil and string.format("%.2f", helpStun) or "-"
			)
		)
	end)
end
local function OrderConcoctionThrow(brewed, gate)
	local why = unstableConcoctionThrowWhy or "none"
	X.LogConcoctionThrow(why, unstableConcoctionThrowTarget, brewed, gate)
	lastThrowWhy, lastThrowBrewed = why, brewed
	if unstableConcoctionThrowTarget ~= throwOrderUnit then
		throwOrderUnit, throwOrderAt = unstableConcoctionThrowTarget, DotaTime()
	end
	bot._alchChaseUntil = nil
	bot:Action_UseAbilityOnEntity(unstableConcoctionThrowAbility, unstableConcoctionThrowTarget)
end
-- Another cast from this file is held while a brew is in hand (X.ConcoctionHoldsCast); one line per 3s.
local function HoldsCastWhileBrewing(castName, brewing, brewed)
	if not X.ConcoctionHoldsCast(castName, brewing, brewed) then
		return false
	end
	if DotaTime() >= (bot._alchHoldLogAt or -999) then
		bot._alchHoldLogAt = DotaTime() + 3
		pcall(
			print,
			string.format("[SHy-ALCHEMIST] t=%.0f concoction hold cast=%s brewed=%.1fs", DotaTime(), castName, brewed)
		)
	end
	return true
end
-- While brewing and not retreating, walk back into range of a throw target (#34). Game 039, 15:09 and 39:01:
-- the brew started in attack mode, the mode changed (push after a farm withdraw, Roshan) and walked him off,
-- and at 5.0s nobody was within the throw range. Only when no real hero is within the start distance (throw
-- range - 175), so it never pulls him out of a fight he is already in, and only toward a hero he can bring
-- into range before the brew explodes. The brew target first, else the nearest hero. Runs last in
-- SkillsComplement: a move order above would cancel his own casts.
-- The enemy tower within radius of a location, or nil.
local function EnemyTowerAt(location, radius)
	for towerId = 0, 10 do
		local tower = GetTower(GetOpposingTeam(), towerId)
		if
			tower ~= nil
			and not tower:IsNull()
			and tower:IsAlive()
			and GetUnitToLocationDistance(tower, location) <= radius
		then
			return tower
		end
	end
	return nil
end
-- #34, game 063 (2255, 3707-3708): keep-range said move=no-tower in push mode with our wave on the tower, and the
-- brew blew up. A tower our team is pushing (2+ of our lane creeps or 2+ other allied heroes within 700 of it, and
-- not shooting at him) does not stop the chase. Read from the units at the tower, not from his mode: once the
-- chase hold below is on, his mode is the hold's.
local function TowerPushedByTeam(tower)
	if tower:GetAttackTarget() == bot then
		return false, 0, 0
	end
	local towerLoc = tower:GetLocation()
	local creeps = 0
	for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if Fu.IsValid(creep) and creep:IsCreep() and GetUnitToLocationDistance(creep, towerLoc) <= 700 then
			creeps = creeps + 1
		end
	end
	local allies = 0
	for _, allyHero in pairs(Fu.GetAlliesNearLoc(towerLoc, 700) or {}) do
		if allyHero ~= bot then
			allies = allies + 1
		end
	end
	return creeps >= 2 or allies >= 2, creeps, allies
end
-- gate: the closed ability gate it runs under (the gated branch of SkillsComplement), nil when open.
function X.ConcoctionKeepRange(brewed, gate)
	local castRange = unstableConcoctionThrowAbility:GetCastRange()
	local nearest, nearestDist = NearestThrowTargets(1600)
	if nearest == nil or nearestDist <= castRange - 175 then
		bot._alchChaseUntil = nil
		return false
	end
	local chaseTarget, chaseDist = nearest, nearestDist
	if CanHitWithThrow(brewTarget) and not Fu.IsSuspiciousIllusion(brewTarget) then
		local brewTargetDist = GetUnitToUnitDistance(bot, brewTarget)
		if brewTargetDist <= 1600 then
			chaseTarget, chaseDist = brewTarget, brewTargetDist
		end
	end
	-- Not under an enemy tower (7.42 npc_units.txt: tower AttackRange 700; 850 leaves a margin) unless our team
	-- is pushing that tower. No exemption by his mode any more: under the chase hold his mode is the hold's, so a
	-- mode test would flip between chase and no chase from one think to the next.
	local tower = EnemyTowerAt(chaseTarget:GetLocation(), 850)
	local towerPushed, towerCreeps, towerAllies = false, 0, 0
	if tower ~= nil then
		towerPushed, towerCreeps, towerAllies = TowerPushedByTeam(tower)
	end
	local secondsLeft = ConcoctionExplodeAt() - brewed
	local reachable = chaseDist - castRange <= bot:GetCurrentMovementSpeed() * secondsLeft
	local move = "yes"
	if RetreatWanted() then
		move = "no-retreat"
	elseif tower ~= nil and not towerPushed then
		move = "no-tower"
	elseif not reachable then
		move = "no-reach"
	end
	if DotaTime() >= (bot._alchKeepLogAt or -999) then
		bot._alchKeepLogAt = DotaTime() + 1
		pcall(function()
			print(
				string.format(
					"[SHy-ALCHEMIST] t=%.0f concoction keep-range target=%s dist=%.0f brewed=%.1fs mode=%s move=%s"
						.. " hold=%s tower=%s towerCreeps=%d towerAllies=%d gate=%s",
					DotaTime(),
					UnitNameOrNone(chaseTarget),
					chaseDist,
					brewed,
					tostring(bot:GetActiveMode()),
					move,
					tostring((bot._alchChaseUntil or -1) > DotaTime()),
					tower ~= nil and (towerPushed and "pushed" or "enemy") or "none",
					towerCreeps,
					towerAllies,
					gate or "open"
				)
			)
		end)
	end
	if move ~= "yes" then
		bot._alchChaseUntil = nil
		return false
	end
	-- Game 063, 7:32: keep-range ordered the move with dist 606 -> 1023 in laning mode: the mode's own move order
	-- replaced it. mode_outpost_generic.lua (heroSpecificDesire alchemist) takes the bot while this is set and
	-- gives no order (bot._outpostHoldUntil), so this move stands. Refreshed every run; it ends with the throw,
	-- the brew, a retreat or a target back in range.
	bot._alchChaseUntil = DotaTime() + 0.3
	bot:Action_MoveToLocation(chaseTarget:GetLocation())
	return true
end
local function ReadContext()
	local context = AbilityContext.Build(bot)
	isEngaging = context.isEngaging
	isRetreating = context.isRetreating
	-- Fu.IsRetreating needs a retreat desire above 0.5; the mode alone already walks him away from his target.
	brewRetreating = isRetreating or bot:GetActiveMode() == BOT_MODE_RETREAT
	isAttacking = Fu.IsAttacking(bot)
	hpRatio = context.hp
end
-- #34, game 065 (t=1203, 1854): after target-lost plan=chase no walk to the other hero ran before he was stunned or
-- silenced (lateGate=1.2s on both). While the gate is closed by a silence, another cast or a queued order and the brew
-- target is gone, the walk (X.ConcoctionKeepRange) runs here too; a move cancels that other cast, which is cheaper
-- than the brew on himself. Not under a stun, hex or channel (he can't move), and not while the throw itself is in
-- its cast point (the caller returns before). Once per brew:
--   [SHy-ALCHEMIST] concoction chase-gate gate= cast= brewed= walked=yes|no retreating=
local function ChaseUnderGate(brewed, gateWhy)
	if not BrewTargetLost() then
		return
	end
	local walked = not brewRetreating and X.ConcoctionKeepRange(brewed, gateWhy)
	if not brewChaseGateLogged then
		brewChaseGateLogged = true
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction chase-gate gate=%s cast=%s brewed=%.1fs walked=%s retreating=%s",
				DotaTime(),
				gateWhy,
				brewGateCast,
				brewed,
				walked and "yes" or "no",
				tostring(brewRetreating)
			)
		)
	end
end
function X.SkillsComplement()
	local brewing, brewed = X.TrackConcoctionBrew()
	X.TrackEnemyTeleports()
	ObserveEnemySpells()
	-- Sampled every think, gate or not, for the retreat hold (ConcoctionRules.RetreatHeld).
	if RetreatWanted() then
		retreatWantedAt = DotaTime()
	end
	if Fu.CanNotUseAbility(bot) then
		if not brewing then
			return
		end
		local gateWhy = AbilityGateReason()
		NoteBrewGate(gateWhy, brewed)
		if gateWhy == "silenced" then
			ReadContext()
			ChaseUnderGate(brewed, gateWhy)
			return
		end
		-- #34, game 057: another cast or a queued order no longer holds a due throw back; the throw
		-- order replaces it. Not while the throw itself is in its cast point, unless (f) the order is older than
		-- X.THROW_REPICK_AFTER (game data: AbilityCastPoint 0.2; turning included it should be out by then)
		-- and the throw now goes to another hero: a new order would restart the cast point, so not every think.
		if not X.ConcoctionGateSoft(gateWhy) then
			return
		end
		local repick = false
		if gateWhy == "casting" and IsThrowInProgress() then
			if throwOrderUnit == nil or DotaTime() - throwOrderAt < X.THROW_REPICK_AFTER then
				return
			end
			repick = true
		end
		ReadContext()
		unstableConcoctionThrowDesire, unstableConcoctionThrowTarget, unstableConcoctionThrowWhy =
			X.ConsiderUnstableConcoctionThrow()
		if unstableConcoctionThrowDesire > 0 then
			if repick then
				if unstableConcoctionThrowTarget == throwOrderUnit then
					return
				end
				OrderConcoctionThrow(brewed, "repick:" .. UnitNameOrNone(throwOrderUnit))
				return
			end
			OrderConcoctionThrow(brewed, gateWhy .. ":" .. brewGateCast)
		else
			-- #34, game 064 (t=2062, gate=queued cast=queued:4): a queued order from his mode kept the walk to
			-- another hero from running once the brew target was gone; game 065: the same under another cast.
			ChaseUnderGate(brewed, gateWhy)
		end
		return
	end
	ReadContext()
	-- The throw comes before Chemical Rage: the Rage has a 0.35s transformation (datafeed: transformation_time)
	-- in which nothing can be thrown, and the brew blows up on him 0.5s after it is full.
	unstableConcoctionThrowDesire, unstableConcoctionThrowTarget, unstableConcoctionThrowWhy =
		X.ConsiderUnstableConcoctionThrow()
	if unstableConcoctionThrowDesire > 0 then
		OrderConcoctionThrow(brewed)
		return
	end
	chemicalRageDesire = X.ConsiderChemicalRage()
	if chemicalRageDesire > 0 and not HoldsCastWhileBrewing("chemical_rage", brewing, brewed) then
		bot:Action_UseAbility(chemicalRageAbility)
		return
	end
	unstableConcoctionDesire, unstableConcoctionTarget, unstableConcoctionWhy = X.ConsiderUnstableConcoction()
	if unstableConcoctionDesire > 0 then
		brewTarget, brewWhy = unstableConcoctionTarget, unstableConcoctionWhy or "none"
		brewHelp = brewWhy == "help" and pendingHelp or nil
		pendingHelp, helpStun = nil, nil
		brewSeen, brewSeenAt = false, 0
		lastThrowWhy, lastThrowBrewed = "none", 0
		lastGateWhy, lastGateBrewed = "none", 0
		brewDisabled, brewLateGate, brewGateCast, brewMaxGap, brewThreatKind = false, 0, "-", 0, "-"
		hpMarkAt = -999
		gapSampleUnit = nil
		runnerSampleDist, runnerSampleAt, brewTargetDist, brewGateTotal = 0, -1, -1, 0
		throwOrderUnit, throwOrderAt = nil, 0
		brewLostAt = -1
		brewRisk, brewChaseGateLogged, brewDisableNoneLogged = nil, false, false
		-- No Town Portal from the start order on (TrackConcoctionBrew refreshes it while brewing).
		bot._noTpUntil = math.max(bot._noTpUntil or -999, DotaTime() + 0.5)
		-- [SHy-ALCHEMIST]: the brew start with its rule and target, throttled to 10s (the order repeats until
		-- it is carried out; game data: AbilityCooldown 17).
		if DotaTime() >= (bot._alchBrewLogAt or -999) then
			bot._alchBrewLogAt = DotaTime() + 10
			pcall(function()
				local hasTarget = Fu.IsValidHero(brewTarget)
				local finish = lastFinishCheck ~= nil and lastFinishCheck.target == brewTarget and lastFinishCheck
					or nil
				print(string.format(
					"[SHy-ALCHEMIST] t=%.0f concoction start why=%s target=%s dist=%.0f targetHp=%.2f mode=%s range=%.0f"
						.. " escape=%s alliesOn=%d byAttack=%d near=%d allyPending=%d lossRate=%.0f horizon=%.1f horizonFor=%s",
					DotaTime(),
					brewWhy,
					UnitNameOrNone(brewTarget),
					hasTarget and GetUnitToUnitDistance(bot, brewTarget) or -1,
					hasTarget and Fu.GetHP(brewTarget) or -1,
					tostring(bot:GetActiveMode()),
					unstableConcoctionThrowAbility:GetCastRange(),
					EscapeNote(brewTarget),
					-- The finish-hit check of this target (kill and engage starts; -1: not run for it).
					finish and finish.alliesOn or -1,
					finish and finish.byAttack or -1,
					finish and finish.near or -1,
					finish and finish.allyPending or -1,
					finish and finish.lossRate or -1,
					finish and finish.horizon or -1,
					finish and finish.horizonFor or "-"
				))
			end)
		end
		bot:Action_UseAbility(unstableConcoctionAbility)
		concoctionStartTime = DotaTime()
		return
	end
	acidSprayDesire, acidSprayLocation, acidSprayWhy, acidSprayCount = X.ConsiderAcidSpray()
	if acidSprayDesire > 0 and not HoldsCastWhileBrewing("acid_spray", brewing, brewed) then
		-- [SHy-ALCHEMIST] acid-spray why= count=: every cast with its rule (#34: games 063-065 could not show how
		-- often it went out). The order repeats until it is carried out, so at most once per 2s (cooldown 21s).
		if DotaTime() >= (bot._alchAcidLogAt or -999) then
			bot._alchAcidLogAt = DotaTime() + 2
			pcall(
				print,
				string.format(
					"[SHy-ALCHEMIST] t=%.0f acid-spray why=%s count=%d mp=%.2f",
					DotaTime(),
					tostring(acidSprayWhy),
					acidSprayCount or 0,
					Fu.GetMP(bot)
				)
			)
		end
		Fu.SetQueuePtToINT(bot, false)
		bot:Action_UseAbilityOnLocation(acidSprayAbility, acidSprayLocation)
		return
	end
	berserkPotionDesire, berserkPotionTarget = X.ConsiderBerserkPotion()
	if berserkPotionDesire > 0 and not HoldsCastWhileBrewing("berserk_potion", brewing, brewed) then
		bot:Action_UseAbilityOnEntity(berserkPotionAbility, berserkPotionTarget)
		return
	end
	-- Not hidden and castable is the pair the throw itself has always been gated on.
	if brewing and not brewRetreating and unstableConcoctionThrowAbility:IsFullyCastable() then
		X.ConcoctionKeepRange(brewed)
	end
end
function X.ConsiderAcidSpray()
	if not acidSprayAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = acidSprayAbility:GetCastRange()
	local castPoint = acidSprayAbility:GetCastPoint()
	local radius = acidSprayAbility:GetSpecialValueInt("radius")
	botTarget = Fu.GetProperTarget(bot)
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, castPoint, 0)
		if aoeLocation.count >= 2 then
			local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
			if enemiesInRadius ~= nil and #enemiesInRadius >= 2 then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "fight", #enemiesInRadius
			end
		end
	end
	if isEngaging then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 900, false, BOT_MODE_NONE)
		-- fix: nInRangeEnemy was an undefined global here, so engaging never used Acid Spray
		local nInRangeEnemy = Fu.GetNearbyHeroes(bot, 900, true, BOT_MODE_NONE)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			-- fix: dropped "target attacking and facing Alchemist": Acid Spray (armor reduction) was then
			-- never thrown on a target that runs, the usual case when Alchemist engages.
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_dazzle_shallow_grave")
			and nearbyAllies ~= nil
			and nInRangeEnemy ~= nil
			and #nearbyAllies >= #nInRangeEnemy
		then
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 900, false, BOT_MODE_NONE)
			if nearbyAllies ~= nil and targetAllies ~= nil and #nearbyAllies >= #targetAllies then
				return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "engage", #nInRangeEnemy
			end
		end
	end
	if isRetreating then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		local nInRangeEnemy = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
		if
			nearbyAllies ~= nil
			and nInRangeEnemy
			and Fu.IsValidHero(nInRangeEnemy[1])
			and Fu.CanCastOnNonMagicImmune(nInRangeEnemy[1])
			and Fu.IsInRange(bot, nInRangeEnemy[1], 600)
			and Fu.IsRunning(nInRangeEnemy[1])
			and nInRangeEnemy[1]:IsFacingLocation(bot:GetLocation(), 30)
			and not Fu.IsSuspiciousIllusion(nInRangeEnemy[1])
			and not Fu.IsDisabled(nInRangeEnemy[1])
		then
			local targetAllies = Fu.GetNearbyHeroes(nInRangeEnemy[1], 800, false, BOT_MODE_NONE)
			if
				targetAllies ~= nil
				and (#targetAllies > #nearbyAllies or hpRatio < 0.45 and bot:WasRecentlyDamagedByAnyHero(2.5))
			then
				return BOT_ACTION_DESIRE_HIGH, bot:GetLocation(), "retreat", #nInRangeEnemy
			end
		end
	end
	-- Push / defend (#34, maintainer 2026-11-21): 3+ enemy lane creeps in the spray area around him, or our creeps
	-- hitting an enemy tower with 2+ enemy creeps near. The old rule needed 5+ creeps AND both lane fronts of
	-- his ASSIGNED lane within 150 of each other, so it almost never fired on a push of another lane or at a
	-- tower. The creeps counted are the ones around him, so the lane is the one he is on.
	-- 7.42 game files: radius 350-500, duration 15, 120 mana, cooldown 21.
	local pushing = Fu.IsPushing(bot)
	if (Fu.IsDefending(bot) or pushing) and Fu.GetMP(bot) > 0.33 then
		local why = pushing and "push" or "defend"
		local laneCreeps = bot:GetNearbyLaneCreeps(castRange, true)
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, 0, 0)
		if laneCreeps ~= nil and #laneCreeps >= 3 and aoeLocation.count >= 3 then
			return BOT_ACTION_DESIRE_MODERATE, aoeLocation.targetloc, why, aoeLocation.count
		end
		if pushing and laneCreeps ~= nil and #laneCreeps >= 2 and aoeLocation.count >= 2 then
			local enemyTowers = bot:GetNearbyTowers(1600, true)
			local allyCreeps = bot:GetNearbyLaneCreeps(1600, false)
			local tower = enemyTowers ~= nil and enemyTowers[1] or nil
			if tower ~= nil and allyCreeps ~= nil then
				for _, creep in pairs(allyCreeps) do
					if Fu.IsValid(creep) and creep:GetAttackTarget() == tower then
						return BOT_ACTION_DESIRE_MODERATE, aoeLocation.targetloc, "push-tower", aoeLocation.count
					end
				end
			end
		end
	end
	if Fu.IsFarming(bot) then
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, 0, 0)
		local neutralCreeps = bot:GetNearbyNeutralCreeps(600)
		local laneCreeps = bot:GetNearbyLaneCreeps(600, true)
		if isAttacking and Fu.GetMP(bot) > 0.33 then
			if
				neutralCreeps ~= nil
				and (
					#neutralCreeps >= 3 and aoeLocation.count >= 3
					or #neutralCreeps >= 2 and aoeLocation.count >= 2 and neutralCreeps[1]:IsAncientCreep()
				)
			then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "farm", aoeLocation.count
			end
			if laneCreeps ~= nil and #laneCreeps >= 4 and aoeLocation.count >= 4 then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "farm", aoeLocation.count
			end
		end
	end
	if Fu.IsLaning(bot) then
		local laneCreeps = bot:GetNearbyLaneCreeps(600, true)
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, 0, 0)
		if isAttacking and Fu.GetMP(bot) > 0.65 then
			if laneCreeps ~= nil and #laneCreeps >= 4 and aoeLocation.count >= 4 then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc, "lane", aoeLocation.count
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, 500)
			and Fu.IsHittingRoshan(bot)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "roshan", 1
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, 400) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "tormentor", 1
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- How a hero the allies are finishing can still get away (maintainer, 2026-11-21): "tp" (teleporting or
-- channeling), "blink" (a Blink Dagger ready and moving), "runner" (moving and not facing him), or nil.
local function EscapeKind(enemyHero)
	if enemyHero:HasModifier("modifier_teleporting") or enemyHero:IsChanneling() then
		return "tp"
	end
	local moving = Fu.IsRunning(enemyHero)
	if not moving then
		return nil
	end
	local okBlink, blinkReady = pcall(function()
		for slot = 0, 5 do
			local item = enemyHero:GetItemInSlot(slot)
			if
				item ~= nil
				and string.find(item:GetName(), "blink", 1, true) ~= nil
				-- Not its cooldown (an enemy's reads 0 and the engine refuses it, #348): the team's record of its casts.
				and EnemySpells.State(enemyHero:GetUnitName(), item:GetName(), DotaTime()) ~= "cooldown"
			then
				return true
			end
		end
		return false
	end)
	if okBlink and blinkReady then
		return "blink"
	end
	if not enemyHero:IsFacingLocation(bot:GetLocation(), 90) then
		return "runner"
	end
	return nil
end
-- His allied heroes (from his own list, within 1600 of him; himself and illusions not) on this enemy hero
-- (ConcoctionRules.AlliesOn): the ones whose attack target it is; when none, the ones within ALLY_ON_RANGE of it while
-- it loses HP (EnemySpells.HealthLossRate: spells too). #34, game 068 t=2899: Ember Spirit and Vengeful Spirit killed
-- Clinkz at 9% with spells, no ally's attack target was Clinkz, the count read 0 and an engage brew started. Game
-- 069: WasRecentlyDamagedByHero on an enemy handle never read true (33 of 33), so it is not used.
-- Returns the count, how many by attack target, how many near it, and its HP loss per second.
local ALLY_ON_RANGE = 1200
local function AlliesOnTarget(enemyHero)
	local byAttack, near = 0, 0
	for _, allyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(allyHero)
			and allyHero:GetUnitName() ~= bot:GetUnitName()
			and not allyHero:IsIllusion()
			and GetUnitToUnitDistance(allyHero, enemyHero) <= ALLY_ON_RANGE
		then
			near = near + 1
			if allyHero:GetAttackTarget() == enemyHero then
				byAttack = byAttack + 1
			end
		end
	end
	local lossRate = EnemySpells.HealthLossRate(enemyHero:GetUnitName(), DotaTime())
	return ConcoctionRules.AlliesOn(byAttack, near, lossRate), byAttack, near, lossRate
end
-- A brew start on a low hero his allies are finishing (ConcoctionRules.AlliesFinishing), for the kill and engage
-- starts. His allies are counted by AlliesOnTarget. Returns nil when it is not that case (the normal rules decide),
-- "save" (no brew) or "help" (start a help brew; pendingHelp holds the escape kind, "held" when it is not escaping),
-- with ConcoctionRules.FinishingPlan: escaping: help, thrown early (X.ConsiderHelpThrow); not escaping with another
-- enemy hero within 1200: save the brew for that one; nobody else near: help anyway, thrown at once (the cooldown is
-- free then).
-- [SHy-ALCHEMIST] concoction no-brew why=save-for-next other= and help-start kind=, each at most every 5s.
local function FinishingCase(enemyHero, rule)
	local targetHp = Fu.GetHP(enemyHero)
	if targetHp >= ConcoctionRules.FINISH_HP then
		return nil
	end
	local alliesOnTarget = AlliesOnTarget(enemyHero)
	if not ConcoctionRules.AlliesFinishing(targetHp, alliesOnTarget) then
		return nil
	end
	local other = nil
	for _, otherHero in pairs(Fu.GetNearbyHeroes(bot, ConcoctionRules.SAVE_RADIUS, true, BOT_MODE_NONE) or {}) do
		if
			otherHero ~= enemyHero
			and Fu.IsValidHero(otherHero)
			and otherHero:IsAlive()
			and not Fu.IsSuspiciousIllusion(otherHero)
		then
			other = otherHero
			break
		end
	end
	local escape = EscapeKind(enemyHero)
	local plan = ConcoctionRules.FinishingPlan(escape, other ~= nil)
	if plan == "save" then
		if DotaTime() >= (bot._alchFinishLogAt or -999) then
			bot._alchFinishLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=save-for-next rule=%s target=%s hp=%.2f allies=%d other=%s",
					DotaTime(),
					rule,
					enemyHero:GetUnitName(),
					targetHp,
					alliesOnTarget,
					other:GetUnitName()
				)
			)
		end
		return "save"
	end
	pendingHelp = { kind = plan == "help" and escape or "held", target = enemyHero }
	if DotaTime() >= (bot._alchHelpLogAt or -999) then
		bot._alchHelpLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction help-start rule=%s target=%s hp=%.2f allies=%d kind=%s other=%s",
				DotaTime(),
				rule,
				enemyHero:GetUnitName(),
				targetHp,
				alliesOnTarget,
				pendingHelp.kind,
				UnitNameOrNone(other)
			)
		)
	end
	return "help"
end
-- #34 (c): logs a kill or engage start that the retreat mode stops (X.ConcoctionRetreatWanted), at most every 5s.
-- The block holds ConcoctionRules.RETREAT_HOLD seconds after the retreat mode last wanted him out (game 065 t=1198:
-- it lasted one think). held=true: the mode does not want him out this think, the hold does. The line prints when
-- held= changes or after 5s.
local function RetreatStopsBrew(enemyHero, rule)
	local wanted, desire, line = RetreatWanted()
	if not ConcoctionRules.RetreatHeld(wanted, retreatWantedAt, DotaTime()) then
		return false
	end
	local held = not wanted
	if DotaTime() >= (bot._alchRetreatNoBrewLogAt or -999) or bot._alchRetreatNoBrewHeld ~= held then
		bot._alchRetreatNoBrewLogAt = DotaTime() + 5
		bot._alchRetreatNoBrewHeld = held
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=retreat-wanted rule=%s target=%s desire=%.2f line=%d mode=%s"
					.. " held=%s since=%.1fs",
				DotaTime(),
				rule,
				enemyHero:GetUnitName(),
				desire,
				line,
				tostring(bot:GetActiveMode()),
				tostring(held),
				retreatWantedAt ~= nil and DotaTime() - retreatWantedAt or -1
			)
		)
	end
	return true
end
-- #34, game 065 (ConcoctionRules.ESCAPE_NAMES): no kill, engage or help brew on a hero with an invisibility or hide
-- escape ready, unless it can't cast now (stunned, hexed, nightmared, silenced). api= is the bot API's own
-- HasInvisibility(false) on that hero, logged to learn whether it reads enemy spells. [SHy-ALCHEMIST] no-brew
-- why=escape-ready ... state=ready since= cd= via=, at most every 5s.
-- Game 067: the API reads enemy cooldowns as 0, so "ready" from the slots alone blocked every brew on Nyx, Clinkz
-- and Dark Willow. Only an escape the team has seen used (EnemySpells), with its cooldown passed since, blocks now;
-- one never seen used (unknown) or seen within its cooldown does not. Game 069 t=2697: nor a hero whose escape buff is
-- on now or was cast this second (EscapeBuffOn; it reads "cooldown" then): [SHy-ALCHEMIST] no-brew why=escape-active.
local function EscapeStopsBrew(enemyHero, rule)
	local active, activeSpell, how = EscapeBuffOn(enemyHero)
	if active then
		if DotaTime() >= (bot._alchEscapeActiveStartLogAt or -999) then
			bot._alchEscapeActiveStartLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=escape-active rule=%s target=%s escape=%s how=%s",
					DotaTime(),
					rule,
					enemyHero:GetUnitName(),
					activeSpell,
					how
				)
			)
		end
		return true
	end
	if EnemyLocked(enemyHero) then
		return false
	end
	local escape = nil
	for _, spell in ipairs(ListedSpellsOf(enemyHero, ConcoctionRules.ESCAPE_NAMES)) do
		if spell.state == "ready" then
			escape = spell
			break
		end
	end
	if escape == nil then
		return false
	end
	if DotaTime() >= (bot._alchEscapeLogAt or -999) then
		bot._alchEscapeLogAt = DotaTime() + 5
		pcall(function()
			local okApi, api = pcall(function()
				return enemyHero:HasInvisibility(false)
			end)
			print(
				string.format(
					"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=escape-ready rule=%s target=%s escape=%s hp=%.2f dist=%.0f"
						.. " api=%s state=%s since=%.0f cd=%.0f via=%s",
					DotaTime(),
					rule,
					enemyHero:GetUnitName(),
					escape.name,
					Fu.GetHP(enemyHero),
					GetUnitToUnitDistance(bot, enemyHero),
					okApi and tostring(api) or "error",
					escape.state,
					DotaTime() - escape.entry.at,
					escape.entry.cooldown or -1,
					escape.entry.via or "-"
				)
			)
		end)
	end
	return true
end
-- Damage of our team already on its way to an enemy hero: our projectiles in flight at it (an attack: the
-- caster's attack damage; a spell: its AbilityDamage, else the caster's attack damage, as for attack-based shots
-- like Acorn Shot) and the next hit of every allied hero attacking it from within its attack range (+100).
-- Not his own. GetIncomingTrackingProjectiles on an enemy hero does list our team's projectiles (game 065 t=3155:
-- proj=245, docs/BOT_API_RUNTIME.md); it still runs in pcall, and the no-brew line prints both parts (proj= in
-- flight, hits= allies' next hits).
local function AllyPendingDamage(enemyHero)
	local projectiles, hits = 0, 0
	pcall(function()
		for _, projectile in pairs(enemyHero:GetIncomingTrackingProjectiles() or {}) do
			local caster = projectile.caster
			if caster ~= nil and not caster:IsNull() and caster:GetTeam() == GetTeam() and caster ~= bot then
				local damage, damageType = caster:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL
				if not projectile.is_attack and projectile.ability ~= nil and not projectile.ability:IsNull() then
					local abilityDamage = projectile.ability:GetAbilityDamage() or 0
					if abilityDamage > 0 then
						damage, damageType = abilityDamage, projectile.ability:GetDamageType()
					end
				end
				projectiles = projectiles + enemyHero:GetActualIncomingDamage(damage, damageType)
			end
		end
	end)
	for _, allyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(allyHero)
			and allyHero ~= bot
			and not allyHero:IsIllusion()
			and allyHero:GetAttackTarget() == enemyHero
			and GetUnitToUnitDistance(allyHero, enemyHero) <= allyHero:GetAttackRange() + 100
		then
			hits = hits + enemyHero:GetActualIncomingDamage(allyHero:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
		end
	end
	return projectiles + hits, projectiles, hits
end
-- The stun range of the brew (game data, datafeed hero 73: min_stun 0.25, max_stun 1.7-3.2), read from the ability.
local function BrewStunRange()
	local minStun = unstableConcoctionAbility:GetSpecialValueFloat("min_stun")
	local maxStun = unstableConcoctionAbility:GetSpecialValueFloat("max_stun")
	if minStun == nil or minStun <= 0 then
		minStun = 0.25
	end
	if maxStun == nil or maxStun <= minStun then
		maxStun = 1.7
	end
	return minStun, maxStun
end
-- Seconds from a brew start until its throw lands on this hero, by the throw the start leads to, and which one:
--   help    the allies are finishing it (ConcoctionRules.AlliesFinishing): the help throw (ConcoctionRules.HelpThrowAt)
--   kill    the kill throw, once the brew's damage kills it (at most the full brew)
--   engage  the earliest disable-risk throw (ConcoctionRules.DISABLE_RISK_AFTER)
-- then the cast point and the flight.
local function BrewHorizon(enemyHero, rule, alliesOn, escape, brewTime, maxDamage)
	local land = ConcoctionRules.LandTime(GetUnitToUnitDistance(bot, enemyHero))
	if ConcoctionRules.AlliesFinishing(Fu.GetHP(enemyHero), alliesOn) then
		local minStun, maxStun = BrewStunRange()
		local tpLeft = escape == "tp" and X.TpTimeLeft(enemyHero) or nil
		return ConcoctionRules.HelpThrowAt(escape or "held", minStun, maxStun, brewTime, tpLeft, land) + land, "help"
	end
	if rule == "kill" then
		local lethalAfter = brewTime
			* enemyHero:GetHealth()
			/ math.max(1, enemyHero:GetActualIncomingDamage(maxDamage, DAMAGE_TYPE_PHYSICAL))
		return math.min(brewTime, lethalAfter) + land, "kill"
	end
	return ConcoctionRules.DISABLE_RISK_AFTER + land, "engage"
end
-- #34, game 064 (ConcoctionRules.FinishedWithoutBrew): no kill, help or engage brew on a hero his next hit or our
-- team's damage on its way kills, whether or not it is running. Games 068-069: nor on one that, with allies on it
-- (AlliesOnTarget), loses HP fast enough to die before the brew's throw lands (BrewHorizon: game 069 t=1498, a help
-- brew on Io at 24% with alliesOn=3 lossRate=892 died 0.8s in), unless it is teleporting or blinking out (that stops
-- the damage). The values are kept for the start line (alliesOn= allyPending= lossRate= horizon=).
-- [SHy-ALCHEMIST] no-brew why=finish-hit by=own-hit|ally-damage|hp-rate ... horizonFor=help|kill|engage, every 5s.
local function FinishHitStopsBrew(enemyHero, rule, brewTime, maxDamage)
	local health = enemyHero:GetHealth()
	local ownHit = enemyHero:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
	local ownInReach = GetUnitToUnitDistance(bot, enemyHero) <= bot:GetAttackRange() + 150
	local allyPending, allyProjectiles, allyHits = AllyPendingDamage(enemyHero)
	local alliesOn, byAttack, near, measuredRate = AlliesOnTarget(enemyHero)
	local escape = EscapeKind(enemyHero)
	local lossRate = 0
	if alliesOn > 0 and escape ~= "tp" and escape ~= "blink" then
		lossRate = measuredRate
	end
	local horizon, horizonFor = BrewHorizon(enemyHero, rule, alliesOn, escape, brewTime, maxDamage)
	lastFinishCheck = {
		target = enemyHero,
		alliesOn = alliesOn,
		byAttack = byAttack,
		near = near,
		allyPending = allyPending,
		lossRate = lossRate,
		horizon = horizon,
		horizonFor = horizonFor,
	}
	local by = ConcoctionRules.FinishedWithoutBrew(health, ownHit, ownInReach, allyPending, lossRate, horizon)
	if by == nil then
		return false
	end
	if DotaTime() >= (bot._alchFinishHitLogAt or -999) then
		bot._alchFinishHitLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=finish-hit by=%s rule=%s target=%s hp=%d hit=%d"
					.. " inReach=%s allyPending=%d proj=%d hits=%d dist=%.0f escape=%s alliesOn=%d byAttack=%d near=%d"
					.. " lossRate=%.0f horizon=%.1f horizonFor=%s",
				DotaTime(),
				by,
				rule,
				enemyHero:GetUnitName(),
				health,
				ownHit,
				tostring(ownInReach),
				allyPending,
				allyProjectiles,
				allyHits,
				GetUnitToUnitDistance(bot, enemyHero),
				tostring(escape),
				alliesOn,
				byAttack,
				near,
				lossRate,
				horizon,
				horizonFor
			)
		)
	end
	return true
end
-- #34 (b), games 063 / 067: his attacks kill this hero about as fast as a brew would (X.ConcoctionKillTooEasy), so no
-- kill and no engage brew on it. Game 067 t=3835: the kill rule skipped Death Prophet at 14% (attackKill=0.80s) and the
-- engage rule then started a brew on her in the same think. A runner, a Blink or a Town Portal still gets the brew
-- (EscapeKind): it needs the stun. Returns attackInstead and lethalAfter (seconds of brewing the kill needs).
-- [SHy-ALCHEMIST] concoction no-brew why=attack-kill rule= ..., at most every 5s per rule.
local easyKillLogAt = {}
local function AttackKillsFirst(enemyHero, brewTime, maxDamage, rule)
	local lethalAfter = brewTime
		* enemyHero:GetHealth()
		/ math.max(1, enemyHero:GetActualIncomingDamage(maxDamage, DAMAGE_TYPE_PHYSICAL))
	-- His attacks: the first hit lands about at once, every next one a full attack later.
	local attackKillSeconds = nil
	if GetUnitToUnitDistance(bot, enemyHero) <= bot:GetAttackRange() + 150 then
		local perHit = enemyHero:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
		local hits = math.ceil(enemyHero:GetHealth() / math.max(1, perHit))
		attackKillSeconds = (hits - 1) * bot:GetSecondsPerAttack()
	end
	local attackInstead = X.ConcoctionKillTooEasy(lethalAfter, attackKillSeconds) and EscapeKind(enemyHero) == nil
	if attackInstead and DotaTime() >= (easyKillLogAt[rule] or -999) then
		easyKillLogAt[rule] = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=attack-kill target=%s hp=%.2f lethalAfter=%.2fs"
					.. " attackKill=%.2fs rule=%s",
				DotaTime(),
				enemyHero:GetUnitName(),
				Fu.GetHP(enemyHero),
				lethalAfter,
				attackKillSeconds or -1,
				rule
			)
		)
	end
	return attackInstead, lethalAfter
end
-- Returns the desire, the hero the brew is for and the rule that fired (kill, channel, engage, retreat).
function X.ConsiderUnstableConcoction()
	if not unstableConcoctionAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	-- fix: Unstable Concoction is NO_TARGET with no AbilityCastRange (game data), so unstableConcoctionAbility:GetCastRange()
	-- was 0 and every check below (castRange, castRange - 200, castRange - 175) found nobody: the brew was never started.
	-- Use the throw's range (775), which is where the brew has to land.
	local castRange = unstableConcoctionThrowAbility:GetCastRange()
	local maxDamage = unstableConcoctionAbility:GetSpecialValueInt("max_damage")
	local brewTime = ConcoctionBrewTime()
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange - 200)
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			if enemyHero:IsChanneling() then
				-- A channeling hero the allies are finishing (often a Town Portal out): a help brew, timed so the
				-- stun lands before the channel ends (X.ConsiderHelpThrow).
				if FinishingCase(enemyHero, "channel") == "help" then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "help"
				end
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "channel"
			end
			if
				Fu.CanKillTarget(enemyHero, maxDamage, DAMAGE_TYPE_PHYSICAL)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_abaddon_aphotic_shield")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_enigma_black_hole_pull")
				and not enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				and not enemyHero:HasModifier("modifier_item_solar_crest_armor_addition")
				and not FinishHitStopsBrew(enemyHero, "kill", brewTime, maxDamage)
				and not EscapeStopsBrew(enemyHero, "kill")
			then
				-- #34: the damage grows with the brew time, so the kill needs this many seconds of brewing.
				-- A target that runs off faster than he follows is out of range by then: no brew for it.
				local attackInstead, lethalAfter = AttackKillsFirst(enemyHero, brewTime, maxDamage, "kill")
				local finishing = nil
				if not attackInstead then
					finishing = FinishingCase(enemyHero, "kill")
					if finishing == "help" and not RetreatStopsBrew(enemyHero, "kill") then
						return BOT_ACTION_DESIRE_HIGH, enemyHero, "help"
					end
				end
				if
					finishing == nil
					and not attackInstead
					and WillStayInThrowRange(enemyHero, lethalAfter, castRange, false)
					and not RetreatStopsBrew(enemyHero, "kill")
				then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "kill"
				end
			end
		end
	end
	if isEngaging then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		local nInRangeEnemy = Fu.GetNearbyHeroes(bot, castRange - 175, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nInRangeEnemy) do
			if
				Fu.IsValidTarget(enemyHero)
				-- #34 (d), game 063 t=2060: an engage start at dist=614 from this list of "within 600": the list is
				-- not exact at its edge, so the distance is checked here.
				and GetUnitToUnitDistance(bot, enemyHero) <= castRange - 175
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not enemyHero:HasModifier("modifier_enigma_black_hole_pull")
				and not enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
				and not enemyHero:HasModifier("modifier_legion_commander_duel")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				-- #34: only a target that is still in range at the earliest early throw (2s).
				and WillStayInThrowRange(enemyHero, retreatThrowDelay, castRange, false)
				-- #34, game 064: a low hero the next hit kills is not a reason for an engage brew either.
				and not FinishHitStopsBrew(enemyHero, "engage", brewTime, maxDamage)
				-- #34, game 065: nor a hero that can turn invisible or hide before the throw lands.
				and not EscapeStopsBrew(enemyHero, "engage")
				-- #34, game 067 t=3835: nor a hero his attacks kill as fast (the kill rule's skip fell through to here).
				and not AttackKillsFirst(enemyHero, brewTime, maxDamage, "engage")
			then
				local targetAllies = Fu.GetNearbyHeroes(enemyHero, 1000, false, BOT_MODE_NONE)
				if nearbyAllies ~= nil and targetAllies ~= nil and #nearbyAllies >= #targetAllies then
					local finishing = FinishingCase(enemyHero, "engage")
					if finishing ~= "save" and not RetreatStopsBrew(enemyHero, "engage") then
						return BOT_ACTION_DESIRE_HIGH, enemyHero, finishing == "help" and "help" or "engage"
					end
				end
			end
		end
	end
	if isRetreating then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, castRange + 175, false, BOT_MODE_NONE)
		local nInRangeEnemy = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		local chaser = nInRangeEnemy ~= nil and nInRangeEnemy[1] or nil
		if
			nearbyAllies ~= nil
			and Fu.IsValidHero(chaser)
			and Fu.CanCastOnNonMagicImmune(chaser)
			and Fu.IsInRange(bot, chaser, castRange - 175)
			and Fu.IsRunning(chaser)
			and chaser:IsFacingLocation(bot:GetLocation(), 30)
			and not Fu.IsSuspiciousIllusion(chaser)
			and not Fu.IsDisabled(chaser)
			and not chaser:HasModifier("modifier_enigma_black_hole_pull")
			and not chaser:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not chaser:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local targetAllies = Fu.GetNearbyHeroes(chaser, 800, false, BOT_MODE_NONE)
			if
				targetAllies ~= nil
				and (#targetAllies > #nearbyAllies or hpRatio < 0.6 and bot:WasRecentlyDamagedByAnyHero(2.2))
			then
				-- #34: a hero within 600 that runs at him was enough, and he then carried the brew away from it.
				-- Now the chaser has to be on him (attacking him, or within 350) and still inside the throw
				-- range at the retreat throw (2s), counting both speeds.
				local chaserDist = GetUnitToUnitDistance(bot, chaser)
				local onHim = chaser:GetAttackTarget() == bot or chaserDist <= 350
				local staysInRange, gapAtThrow = WillStayInThrowRange(chaser, retreatThrowDelay, castRange, true)
				if onHim and staysInRange then
					return BOT_ACTION_DESIRE_HIGH, chaser, "retreat"
				end
				if DotaTime() >= (bot._alchSkipLogAt or -999) then
					bot._alchSkipLogAt = DotaTime() + 5
					pcall(function()
						print(
							string.format(
								"[SHy-ALCHEMIST] t=%.0f concoction no-brew why=retreat chaser=%s dist=%.0f onHim=%s gapAt2s=%.0f",
								DotaTime(),
								UnitNameOrNone(chaser),
								chaserDist,
								tostring(onHim),
								gapAtThrow
							)
						)
					end)
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Enemy Town Portals in sight (#34): is the modifier's time left real? Game 063 (t=1834) read 3.00 left on a Zeus
-- TP, the full channel. On the first think an enemy hero within 1600 has modifier_teleporting, its time left is
-- read; 0.2s or more later it is read again (ConcoctionRules.TpReadIsReal). One line per TP:
--   [SHy-ALCHEMIST] tp-left target= first= second= dt= real=yes|no|unknown channel=
-- (unknown: the TP ended or went out of sight before the second read). Keyed by player ID.
local tpSeen = {}
local function TpChannelOf(enemyHero)
	local okBoots, hasBoots2 = pcall(function()
		for slot = 0, 5 do
			local item = enemyHero:GetItemInSlot(slot)
			if item ~= nil and item:GetName() == "item_travel_boots_2" then
				return true
			end
		end
		return false
	end)
	if okBoots and hasBoots2 then
		return ConcoctionRules.TP_CHANNEL_BOOTS2
	end
	return ConcoctionRules.TP_CHANNEL
end
local function LogTpLeft(entry)
	entry.logged = true
	local real = entry.real == true and "yes" or entry.real == false and "no" or "unknown"
	pcall(
		print,
		string.format(
			"[SHy-ALCHEMIST] t=%.0f tp-left target=%s first=%.2f second=%.2f dt=%.2f real=%s channel=%.1f",
			DotaTime(),
			entry.name,
			entry.first,
			entry.second or -1,
			entry.dt or -1,
			real,
			entry.channel
		)
	)
end
function X.TrackEnemyTeleports()
	local now = DotaTime()
	local seenNow = {}
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:HasModifier("modifier_teleporting") then
			local id = enemyHero:GetPlayerID()
			seenNow[id] = true
			local read = Fu.GetModifierTime(enemyHero, "modifier_teleporting")
			local entry = tpSeen[id]
			if entry == nil then
				tpSeen[id] = {
					seenAt = now,
					first = read,
					channel = TpChannelOf(enemyHero),
					name = enemyHero:GetUnitName(),
				}
			elseif entry.second == nil and now - entry.seenAt >= 0.2 then
				entry.second, entry.dt = read, now - entry.seenAt
				entry.real = ConcoctionRules.TpReadIsReal(entry.first, entry.second, entry.dt)
				LogTpLeft(entry)
			end
		end
	end
	for id, entry in pairs(tpSeen) do
		if not seenNow[id] then
			if not entry.logged then
				LogTpLeft(entry)
			end
			tpSeen[id] = nil
		end
	end
end
-- Seconds left of a target's teleport for the help throw (ConcoctionRules.TpTimeLeft): the read when it proved
-- real, else the time since it was first seen, with the read as an upper bound. 0 when nothing is known.
function X.TpTimeLeft(target)
	local read = Fu.GetModifierTime(target, "modifier_teleporting")
	local entry = tpSeen[target:GetPlayerID()]
	if entry == nil then
		return read
	end
	return ConcoctionRules.TpTimeLeft(entry.seenAt, DotaTime(), entry.channel, read, entry.real)
end
-- A help brew (FinishingCase) goes out early, as soon as ConcoctionRules.HelpThrowNow says: the stun of the brew
-- so far (linear from min_stun at 0s to max_stun at brew_time, read from the ability) covers about 1s for a runner
-- or a Blink, the stun lands before a Town Portal or channel ends (throw cast point and projectile_speed from the
-- throw ability), or at once for a held hero with nobody else near. Returns the target, or nil.
function X.ConsiderHelpThrow(brewed, castRange)
	if brewHelp == nil then
		return nil
	end
	local target = brewHelp.target
	if
		not Fu.IsValidHero(target)
		or not target:IsAlive()
		or not target:CanBeSeen()
		or not Fu.CanCastOnNonMagicImmune(target)
	then
		return nil
	end
	local distance = GetUnitToUnitDistance(bot, target)
	if distance > castRange then
		return nil
	end
	local minStun, maxStun = BrewStunRange()
	local stun = ConcoctionRules.StunAt(brewed, minStun, maxStun, ConcoctionBrewTime())
	local speed = unstableConcoctionThrowAbility:GetSpecialValueInt("projectile_speed")
	local okPoint, castPoint = pcall(function()
		return unstableConcoctionThrowAbility:GetCastPoint()
	end)
	local landTime = ConcoctionRules.LandTime(
		distance,
		okPoint and type(castPoint) == "number" and castPoint or nil,
		speed ~= nil and speed > 0 and speed or nil
	)
	local tpLeft = nil
	if brewHelp.kind == "tp" then
		tpLeft = X.TpTimeLeft(target)
	end
	if not ConcoctionRules.HelpThrowNow(brewHelp.kind, brewed, stun, tpLeft, landTime) then
		return nil
	end
	helpStun = stun
	return target
end
-- Returns the desire, the target and the rule that fired (the caller logs the throw).
function X.ConsiderUnstableConcoctionThrow()
	if unstableConcoctionThrowAbility:IsHidden() or not unstableConcoctionThrowAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = unstableConcoctionThrowAbility:GetCastRange()
	local maxDamage = unstableConcoctionAbility:GetSpecialValueInt("max_damage")
	local brewed = DotaTime() - concoctionStartTime
	-- #34: what this brew does if thrown now, with a 10% margin (see X.ConcoctionDamageAt). The kill throw
	-- used max_damage and waited for 4.25s: a target that could die earlier got away or died to an ally first
	-- (game 043, 34:56: Kez at 6% HP, the brew ended with nobody in range).
	local damageNow = X.ConcoctionDamageAt(maxDamage, brewed, ConcoctionBrewTime()) * 0.9
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			-- #34: a channel is interrupted now. Any brew stuns (game data: min_stun 0.25), and waiting for
			-- 4.25s let a Town Portal finish (7.42 items.txt: item_tpscroll AbilityChannelTime 3.0; game 043,
			-- 41:23: Kez teleported out, the brew blew up on him).
			-- The help brew's own target: X.ConsiderHelpThrow times the throw to the channel's end.
			if enemyHero:IsChanneling() and not (brewHelp ~= nil and brewHelp.target == enemyHero) then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "channel"
			end
			if
				Fu.CanKillTarget(enemyHero, damageNow, DAMAGE_TYPE_PHYSICAL)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_abaddon_aphotic_shield")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_enigma_black_hole_pull")
				and not enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				and not enemyHero:HasModifier("modifier_item_solar_crest_armor_addition")
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "kill"
			end
		end
	end
	local helpTarget = X.ConsiderHelpThrow(brewed, castRange)
	if helpTarget ~= nil then
		return BOT_ACTION_DESIRE_HIGH, helpTarget, "help-early"
	end
	local nearestCastable, nearestCastableDist = NearestCastable(nearbyEnemies)
	if nearestCastable ~= nil then
		-- The brew target when it is in range, else the nearest hero.
		local preferredTarget = nearestCastable
		if
			not BrewTargetLost()
			and Fu.CanCastOnNonMagicImmune(brewTarget)
			and not Fu.IsSuspiciousIllusion(brewTarget)
			and GetUnitToUnitDistance(bot, brewTarget) <= castRange
		then
			preferredTarget = brewTarget
		end
		-- #34, game 057: throw before a likely disable instead of holding the brew for the full stun (see
		-- X.ConcoctionThreat).
		local threatInfo = ReadBrewThreat()
		local threat = X.ConcoctionThreat(brewed, threatInfo)
		if threat ~= nil then
			brewThreatKind = threat
			return BOT_ACTION_DESIRE_HIGH, preferredTarget, "stun-threat"
		end
		-- #34, game 065 t=126 (ConcoctionRules.RetreatBrewThrowNow): a retreat brew goes out from 1.5s brewed at the
		-- first hero in range, whatever his mode is now.
		if ConcoctionRules.RetreatBrewThrowNow(brewWhy, brewed, true) then
			return BOT_ACTION_DESIRE_HIGH, preferredTarget, "retreat"
		end
		-- #34, game 065 (ConcoctionRules.DisableRisk): from 2s brewed, thrown while an enemy hero has a stun, silence,
		-- hex or Eul's that counts as a risk (NearDisableReady; game 067: ready means seen used and its cooldown passed,
		-- an unknown one counts within 600 or when that hero faces him; Wind Waker, Eul's and Death Prophet's Silence
		-- reach 1350), or while he is being hit (10% of his HP within 1s). Latched for the brew: once it fired the throw
		-- is repeated until it goes out. threat= on the throw line: disable-ready:<spell>@<hero>/<state>/d=<distance>
		-- or hit:<share>.
		if brewRisk == nil and brewed >= ConcoctionRules.DISABLE_RISK_AFTER then
			local disableName, disableHero, disableState, disableDist, nearestMiss = NearDisableReady()
			local risk = ConcoctionRules.DisableRisk(brewed, disableName, threatInfo.hpLost)
			-- Game 067 t=2334: why no disable counted (Death Prophet's Wind Waker 2.5s into the brew), once per brew:
			--   [SHy-ALCHEMIST] concoction disable-none brewed= hero= spell= dist= range= facing= state= apiReady= mp= cost=
			if risk == nil and nearestMiss ~= nil and not brewDisableNoneLogged then
				brewDisableNoneLogged = true
				pcall(
					print,
					string.format(
						"[SHy-ALCHEMIST] t=%.0f concoction disable-none brewed=%.1fs hero=%s spell=%s dist=%.0f range=%.0f"
							.. " facing=%s state=%s apiReady=%s mp=%.0f cost=%.0f",
						DotaTime(),
						brewed,
						UnitNameOrNone(nearestMiss.hero),
						nearestMiss.spell.name,
						nearestMiss.distance,
						nearestMiss.range,
						tostring(nearestMiss.facing),
						nearestMiss.spell.state,
						tostring(nearestMiss.spell.apiReady),
						nearestMiss.spell.mana or -1,
						nearestMiss.spell.cost or -1
					)
				)
			end
			if risk == "disable-ready" then
				brewRisk = string.format(
					"disable-ready:%s@%s/%s/d=%.0f",
					disableName,
					UnitNameOrNone(disableHero),
					tostring(disableState),
					disableDist or -1
				)
			elseif risk == "hit" then
				brewRisk = string.format("hit:%.2f", threatInfo.hpLost)
			end
		end
		if brewRisk ~= nil then
			return BOT_ACTION_DESIRE_HIGH, preferredTarget, "disable-risk"
		end
		-- #34, game 057: the brew target died or went out of sight (16:27: Zeus died 1s into the brew; at 2.6s
		-- Puck stood at 614, inside the throw range, and no rule threw at him before he left). Any other hero in
		-- range takes the brew from 1.0s on.
		-- (f), game 063 t=2256: thrown at Weaver at 772 of 775 at 4.0s, the cast never went out and nobody was in
		-- range after it. Until 3.0s brewed only a hero within 0.9 of the range takes it (keep-range walks him
		-- closer to a farther one); from 3.0s the nearest one, wherever it is in the range. Game 067 t=1346: while
		-- retreating keep-range does not walk him, so any hero in the range takes it from 1.0s.
		if brewed >= 1.0 and BrewTargetLost() then
			if
				nearestCastableDist <= castRange * X.TARGET_LOST_INNER
				or brewed >= X.TARGET_LOST_ANY_AFTER
				or brewRetreating
			then
				return BOT_ACTION_DESIRE_HIGH, nearestCastable, "target-lost"
			end
		end
		-- #34, game 067 t=813 (ConcoctionRules.RunnerThrowNow): the brew target turned and ran, and no throw went out
		-- before it was out of range. Its own distance is sampled (the last-target rule below samples the nearest
		-- hero, which may be another one).
		if not BrewTargetLost() and CanHitWithThrow(brewTarget) and not Fu.IsSuspiciousIllusion(brewTarget) then
			local now = DotaTime()
			local targetDist = GetUnitToUnitDistance(bot, brewTarget)
			if runnerSampleAt < 0 or now - runnerSampleAt > 1.0 then
				runnerSampleDist, runnerSampleAt = targetDist, now
			elseif now - runnerSampleAt >= 0.2 then
				local rate = (targetDist - runnerSampleDist) / (now - runnerSampleAt)
				runnerSampleDist, runnerSampleAt = targetDist, now
				local runningAway = Fu.IsRunning(brewTarget) and not brewTarget:IsFacingLocation(bot:GetLocation(), 90)
				if ConcoctionRules.RunnerThrowNow(brewed, targetDist, rate, castRange, runningAway) then
					return BOT_ACTION_DESIRE_HIGH, brewTarget, "runner"
				end
			end
		end
	end
	if isEngaging then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		local nInRangeEnemy = Fu.GetNearbyHeroes(bot, castRange - 175, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nInRangeEnemy) do
			if
				Fu.IsValidTarget(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not enemyHero:HasModifier("modifier_enigma_black_hole_pull")
				and not enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
				and not enemyHero:HasModifier("modifier_legion_commander_duel")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and brewed >= fullBrewThrowDelay
			then
				local targetAllies = Fu.GetNearbyHeroes(enemyHero, 1000, false, BOT_MODE_NONE)
				if nearbyAllies ~= nil and targetAllies ~= nil and #nearbyAllies >= #targetAllies then
					return BOT_ACTION_DESIRE_HIGH, enemyHero, "engage"
				end
			end
		end
	end
	-- Retreating: from 2s brewed, the nearest hero in range. #34: it also asked for "outnumbered, or below 60%
	-- HP and just hit"; without that he carried the brew away and it blew up on him (game 040, 3:35-3:40:
	-- retreat at 0.60 with 83% HP, two enemies near, "no-target" at 5.0s).
	if
		isRetreating
		and brewed >= retreatThrowDelay
		and nearestCastable ~= nil
		and not nearestCastable:HasModifier("modifier_enigma_black_hole_pull")
		and not nearestCastable:HasModifier("modifier_faceless_void_chronosphere_freeze")
		and not nearestCastable:HasModifier("modifier_necrolyte_reapers_scythe")
	then
		return BOT_ACTION_DESIRE_HIGH, nearestCastable, "retreat"
	end
	-- #34, losing the last target: every hero he can throw at is in the outer fifth of the range and the
	-- nearest one leaves it within a second at the measured rate (his own walking included, whatever mode
	-- moves him). Thrown at any brew time: a weak throw (game data: min_stun 0.25, min_damage 0) beats the
	-- full stun and damage on himself. Games 039 (32:38) and 040 (7:55, 9:03): the 4.3s throw was ordered on
	-- a hero at the edge, never carried out, and 0.7s later nobody was in range.
	if nearestCastable ~= nil then
		local now = DotaTime()
		if gapSampleUnit ~= nearestCastable or now - gapSampleAt > 1.0 then
			gapSampleUnit, gapSampleDist, gapSampleAt = nearestCastable, nearestCastableDist, now
		elseif now - gapSampleAt >= 0.2 then
			local rate = (nearestCastableDist - gapSampleDist) / (now - gapSampleAt)
			gapSampleDist, gapSampleAt = nearestCastableDist, now
			if
				brewed >= 0.3
				and nearestCastableDist > castRange * 0.8
				and X.ConcoctionSecondsInRange(nearestCastableDist, rate, castRange) < 1.0
			then
				return BOT_ACTION_DESIRE_HIGH, nearestCastable, "last-target"
			end
		end
	else
		gapSampleUnit = nil
	end
	-- Fallback: the nearest hero in range once the brew is (nearly) full. Game data: brew_time 5.0 for the
	-- full stun/damage. It used the 2s gate (retreatThrowDelay), so whenever an enemy was in range it threw
	-- at ~2s, ahead of the 4.25s (fullBrewThrowDelay) engage branch above. #34: it took the first hero of the
	-- list, anywhere within the range; the nearest one is the one the order reaches.
	if nearestCastable ~= nil and brewed >= fullBrewThrowDelay then
		return BOT_ACTION_DESIRE_HIGH, nearestCastable, "fallback"
	end
	-- Forced throw before the brew explodes on him (5.5s; 0.2s cast point): from 5.0s brewed, the nearest
	-- enemy hero he can target, illusions included. The throw targets heroes only (game data: target type
	-- HERO, flag NOT_CREEP_HERO), so with no hero in range nothing can be thrown and it is logged.
	local explodeAt = ConcoctionExplodeAt()
	-- Early throw: from 2s brewed, a target near the edge of range that is not facing him is walking away;
	-- throw now instead of holding to 4.25s and losing it (game 038: 13 self-explosions, "no-target" at 5.0s).
	if brewed >= retreatThrowDelay and brewed < explodeAt - 0.5 then
		for _, enemyHero in pairs(nearbyEnemies or {}) do
			if
				CanHitWithThrow(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and GetUnitToUnitDistance(bot, enemyHero) > castRange * 0.8
				and not enemyHero:IsFacingLocation(bot:GetLocation(), 90)
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero, "leaving"
			end
		end
	end
	if brewed >= explodeAt - 0.5 and brewed < explodeAt + 1 then
		-- Prefer a real hero; otherwise the nearest illusion (the explosion is AoE, so a real hero next to
		-- it is hit too). Game 039, 30:42: the old filter (Fu.CanCastOnNonMagicImmune) rejects suspicious
		-- illusions, so with only Phantom Lancer's illusions in range the brew blew up on him.
		local nearest, _, nearestIllusion = NearestThrowTargets(castRange + 100)
		if nearest == nil then
			nearest = nearestIllusion
		end
		if nearest ~= nil then
			return BOT_ACTION_DESIRE_ABSOLUTE, nearest, "forced"
		end
		if DotaTime() >= (bot._alchNoTargetLogAt or -999) then
			bot._alchNoTargetLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-ALCHEMIST] t=%.0f concoction throw why=no-target brewed=%.1fs explode=%.1f",
					DotaTime(),
					brewed,
					explodeAt
				)
			)
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderChemicalRage()
	if not chemicalRageAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	botTarget = Fu.GetProperTarget(bot)
	if Fu.IsInTeamFight(bot, 1200) then
		local enemiesNearby = Fu.GetEnemiesNearLoc(bot:GetLocation(), 700)
		if enemiesNearby ~= nil and #enemiesNearby >= 2 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if isEngaging then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, 800)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_enigma_black_hole_pull")
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1000, false, BOT_MODE_NONE)
			if nearbyAllies ~= nil and targetAllies ~= nil and #nearbyAllies >= #targetAllies then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if isRetreating then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE)
		local nInRangeEnemy = Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE)
		if
			nearbyAllies ~= nil
			and nInRangeEnemy ~= nil
			and Fu.IsValidHero(nInRangeEnemy[1])
			and Fu.IsRunning(nInRangeEnemy[1])
			and nInRangeEnemy[1]:IsFacingLocation(bot:GetLocation(), 30)
			and not Fu.IsSuspiciousIllusion(nInRangeEnemy[1])
			and not Fu.IsDisabled(nInRangeEnemy[1])
			and not nInRangeEnemy[1]:HasModifier("modifier_enigma_black_hole_pull")
			and not nInRangeEnemy[1]:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not nInRangeEnemy[1]:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local targetAllies = Fu.GetNearbyHeroes(nInRangeEnemy[1], 800, false, BOT_MODE_NONE)
			if
				targetAllies ~= nil
				and (#targetAllies > #nearbyAllies or hpRatio < 0.35 and bot:WasRecentlyDamagedByAnyHero(1.5))
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsFarming(bot) then
		if isAttacking and Fu.IsValid(botTarget) and botTarget:IsCreep() and hpRatio < 0.3 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(bot, botTarget, 500)
			and Fu.IsHittingRoshan(bot)
			and (Fu.IsModeTurbo() and DotaTime() < 15 * 60 or DotaTime() < 30 * 60)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, 400)
			and isAttacking
			and (Fu.IsModeTurbo() and DotaTime() < 16 * 60 or DotaTime() < 32 * 60)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Berserk Potion (Aghanim's Shard, #184). Game data in bots/lib/systems/berserk_potion_rules.lua: ally or himself,
-- spell-immune allies too, range 800, cooldown 35, mana 75, basic dispel, +50 attack speed, +30% move speed,
-- +40 HP regen for 15 s. The rules, in this order: dispel an ally (or himself) under a basic-dispellable root,
-- silence or slow; save a hurt ally chased by enemy heroes; buff a core hitting an enemy hero.
local BerserkPotionRules = require(GetScriptDirectory() .. "/lib/systems/berserk_potion_rules")
local hasDispelLib, DispelLib = pcall(require, GetScriptDirectory() .. "/lib/systems/dispel")
-- 7.42 abilities_english.txt: DOTA_Tooltip_modifier_alchemist_berserk_potion.
local BERSERK_POTION_MODIFIER = "modifier_alchemist_berserk_potion"
-- A target whose order was refused (BerserkPotionRules.OrderStep) is left out for this many seconds.
local BERSERK_POTION_REFUSED_HOLD = 10
local function shortName(unit)
	return unit ~= nil and (string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")) or "-"
end
-- [SHy-ALCHEMIST] berserk-skip: why the potion is not thrown, only when the reason changes (at most every 2 s).
function X.LogBerserkSkip(why)
	if bot._potionSkipWhy == why or DotaTime() < (bot._potionSkipLogAt or -999) then
		return
	end
	bot._potionSkipWhy = why
	bot._potionSkipLogAt = DotaTime() + 2
	pcall(
		print,
		string.format(
			"[SHy-ALCHEMIST] t=%.0f alchemist berserk-skip why=%s level=%d mana=%d hp=%.2f",
			DotaTime(),
			why,
			berserkPotionAbility:GetLevel() or 0,
			math.floor(bot:GetMana()),
			hpRatio or 0
		)
	)
end
-- Why the potion cannot be thrown now, or nil. The first time it can (the Shard granted it), one berserk-ready line.
function X.BerserkPotionBlocked()
	local ability = berserkPotionAbility
	-- The safe proxy (SafeAbility) has no name.
	if ability == nil or ability:GetName() ~= "alchemist_berserk_potion" or ability:IsNull() then
		return "missing"
	end
	if ability:IsHidden() then
		return "hidden"
	end
	if not ability:IsTrained() then
		return "untrained"
	end
	if not bot._potionReadyLogged then
		bot._potionReadyLogged = true
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f alchemist berserk-ready level=%d range=%d mana=%d cooldown=%.0f",
				DotaTime(),
				ability:GetLevel() or 0,
				ability:GetCastRange() or 0,
				ability:GetManaCost() or 0,
				ability:GetCooldown() or 0
			)
		)
	end
	if not ability:IsCooldownReady() then
		return "cooldown"
	end
	if bot:GetMana() < (ability:GetManaCost() or 0) then
		return "mana"
	end
	if not ability:IsFullyCastable() or not ability:IsActivated() then
		return "not-castable"
	end
	return nil
end
function X.ConsiderBerserkPotion()
	local blocked = X.BerserkPotionBlocked()
	if blocked ~= nil then
		X.LogBerserkSkip(blocked)
		return BOT_ACTION_DESIRE_NONE, nil
	end
	-- Every rule needs an enemy hero near: none within 1600, nothing to read.
	local enemies = {}
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) then
			enemies[#enemies + 1] = enemyHero
		end
	end
	if #enemies == 0 then
		X.LogBerserkSkip("no-enemies")
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = berserkPotionAbility:GetCastRange()
	local allies = Fu.GetNearbyHeroes(bot, castRange + 100, false, BOT_MODE_NONE) or {}
	local hasSelf = false
	for _, allyHero in pairs(allies) do
		if allyHero == bot then
			hasSelf = true
		end
	end
	if not hasSelf then
		allies[#allies + 1] = bot
	end
	local refused = bot._potionRefused or {}
	local units, candidates = {}, {}
	for _, allyHero in pairs(allies) do
		if
			Fu.IsValidHero(allyHero)
			and not allyHero:IsIllusion()
			and not allyHero:IsInvulnerable()
			and DotaTime() >= (refused[shortName(allyHero)] or -999)
			-- Press the Attack already dispels and gives attack speed.
			and not allyHero:HasModifier("modifier_legion_commander_press_the_attack")
		then
			local threatNear, chasers = false, 0
			for _, enemyHero in pairs(enemies) do
				local dist = GetUnitToUnitDistance(allyHero, enemyHero)
				if dist <= 1200 then
					threatNear = true
				end
				if dist <= 900 then
					chasers = chasers + 1
				end
			end
			local recentlyHit = allyHero:WasRecentlyDamagedByAnyHero(2.0)
			local attackTarget = Fu.GetProperTarget(allyHero)
			local fighting = Fu.IsValidHero(attackTarget)
				and attackTarget:GetTeam() ~= bot:GetTeam()
				and GetUnitToUnitDistance(allyHero, attackTarget) <= allyHero:GetAttackRange() + 150
			-- The debuff scan (32 modifier reads) only where the dispel rule can fire.
			local analysis = hasDispelLib and (threatNear or recentlyHit) and DispelLib.AnalyzeDebuffs(allyHero) or nil
			units[#units + 1] = allyHero
			candidates[#candidates + 1] = {
				buffed = allyHero:HasModifier(BERSERK_POTION_MODIFIER),
				basicScore = analysis and analysis.basicScore or 0,
				rootSilence = (allyHero:IsRooted() or allyHero:IsSilenced())
					and not allyHero:IsStunned()
					and not allyHero:IsHexed(),
				threatened = threatNear or recentlyHit,
				hp = Fu.GetHP(allyHero),
				chasers = chasers,
				recentlyHit = recentlyHit,
				core = Fu.IsCore(allyHero),
				fighting = fighting,
			}
		end
	end
	local index, why = BerserkPotionRules.Pick(candidates)
	if index == nil then
		X.LogBerserkSkip("no-target")
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local target = units[index]
	if X.NoteBerserkPotionOrder(target, why) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	return BOT_ACTION_DESIRE_HIGH, target
end
-- A brew in hand: another change may hold the other casts while brewing, so those seconds are not an order.
-- 7.42 abilities_english.txt: DOTA_Tooltip_modifier_alchemist_unstable_concoction; the throw ability is shown only
-- while brewing (datafeed note: "While brewing, this ability is replaced by Unstable Concoction Throw").
function X.IsBrewingForPotion()
	return bot:HasModifier("modifier_alchemist_unstable_concoction")
		or (unstableConcoctionThrowAbility:GetCastRange() > 0 and not unstableConcoctionThrowAbility:IsHidden())
end
-- The throw ConsiderBerserkPotion returns (SkillsComplement casts it): log it at most once per 3 s. A target ordered
-- for 3 s in range with no throw was refused: it is left out for BERSERK_POTION_REFUSED_HOLD s (berserk-refused) and
-- this returns true. Not counted while brewing (X.IsBrewingForPotion).
function X.NoteBerserkPotionOrder(target, why)
	local name = shortName(target)
	if X.IsBrewingForPotion() then
		bot._potionOrder = nil
		return false
	end
	local inRange = GetUnitToUnitDistance(bot, target) <= berserkPotionAbility:GetCastRange()
	local order, refused = BerserkPotionRules.OrderStep(
		bot._potionOrder,
		name,
		DotaTime(),
		inRange,
		berserkPotionAbility:IsCooldownReady()
	)
	bot._potionOrder = order
	if refused then
		bot._potionRefused = bot._potionRefused or {}
		bot._potionRefused[name] = DotaTime() + BERSERK_POTION_REFUSED_HOLD
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f alchemist berserk-refused target=%s why=%s self=%s hold=%d",
				DotaTime(),
				name,
				why or "-",
				tostring(target == bot),
				BERSERK_POTION_REFUSED_HOLD
			)
		)
		return true
	end
	bot._potionSkipWhy = nil
	if DotaTime() >= (bot._potionLogAt or -999) then
		bot._potionLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-ALCHEMIST] t=%.0f alchemist berserk-potion target=%s why=%s hp=%.2f self=%s dist=%d mana=%d",
				DotaTime(),
				name,
				why or "-",
				Fu.GetHP(target),
				tostring(target == bot),
				math.floor(GetUnitToUnitDistance(bot, target)),
				math.floor(bot:GetMana())
			)
		)
	end
	return false
end
return X
