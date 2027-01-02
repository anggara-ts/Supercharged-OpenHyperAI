-- Hero-specific helper: special units.
local X = {}
local bot
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local SpecialUnitRules = require(GetScriptDirectory() .. "/lib/systems/special_unit_rules")
-- The walks over the enemy unit list (#543). GetDesire used to walk GetUnitList(UNIT_LIST_ENEMIES), every enemy unit
-- the team sees, four times and more per call (the serpent ward check for the bot and for every ally within 1800, the
-- deward fallback, the nearest Tombstone, the main loop), and two of those walks asked Fu.CanBeAttacked (some 15
-- engine calls) for every unit before any cheaper test. Now:
--   one walk per call (X.SpecialCandidates) keeps the valid units a rule of this file can pick, in the engine's
--   order, and the other walks go over that short list: the units a rule names (X.SPECIAL_NAME_PARTS) and, within the
--   main loop's 1600, the creeps another hero controls (X.ControlledCreepKind, #14; before that: two modifiers);
--   the cheap test comes first: the range before Fu.CanBeAttacked in the main loop, the ward's name before it in the
--   deward fallback (the same tests joined by "and", in another order).
-- Measured against the old code with the A/B harness in 15 headless games with two lineups: 0.05 to 0.10 ms less per
-- team frame, faster in every read; this form (with the modifier units) in the last three: 0.052 and 0.069 ms (issue
-- 543, rounds 3 to 6).
-- No decision changes (tests/test_special_units_scan.lua: the short list against every enemy unit, in 13 scenes).
-- One field differs: after a desire of 0, bot.special_unit_target is nil or a unit of the short list, where the old
-- loop left the last attackable unit in range. Nothing reads it then: mode_team_roam_generic.lua reads it behind
-- hasSpecialUnitTarget, which a desire call sets only with a target it chose itself (the Swarm beetle rule, which
-- returns before this step, or a special-unit desire above 0), and X.Think has no caller.
-- Every text a rule of this file looks for in an enemy unit's name (the main loop of GetDesire, the serpent ward,
-- ward and Tombstone helpers). A new rule adds its text here: tests/test_special_units_scan.lua compares the list
-- with the string.find calls of this file.
X.SPECIAL_NAME_PARTS = {
	"rattletrap_cog",
	"zeus_cloud",
	"land_mine",
	"juggernaut_healing_ward",
	"roshans_banner",
	"ignis_fatuus",
	"siege",
	"shadow_shaman_ward",
	"invoker_forged_spirit",
	"venomancer_plague_ward",
	"clinkz_skeleton_archer",
	"pugna_nether_ward",
	"grimstroke_ink_creature",
	"tidehunter_anchor",
	"gyrocopter_homing_missile",
	"lone_druid_bear",
	"npc_dota_brewmaster",
	"visage_familiar",
	"lycan_wolf",
	"eidolon",
	"beastmaster_boar",
	"beastmaster_greater_boar",
	"furion_treant",
	"broodmother_spiderling",
	"skeleton_warrior",
	"observer_wards",
	"sentry_wards",
	"phoenix_sun",
	"tombstone",
	"undying_zombie",
	"warlock_golem",
}
local specialNameKnown = {} -- unit name -> true / false, filled as names are met (a game has a few dozen)
function X.IsSpecialName(name)
	local known = specialNameKnown[name]
	if known == nil then
		known = false
		for index = 1, #X.SPECIAL_NAME_PARTS do
			if string.find(name, X.SPECIAL_NAME_PARTS[index], 1, true) then
				known = true
				break
			end
		end
		specialNameKnown[name] = known
	end
	return known
end
-- The valid enemy units a rule of this file can pick, in the engine's order: the named ones at any
-- distance (the helpers have their own ranges), and the creeps another hero controls (X.ControlledCreepKind, #14:
-- they keep a plain creep name) within the main loop's 1600 of the thinking bot (no other walk uses them). A rule
-- that picks a unit by anything else than a listed name adds its test here: tests/test_special_units_scan.lua
-- refuses a unit:HasModifier call in the loop.
function X.SpecialCandidates(thinker)
	local list = {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES)) do
		if Fu.IsValid(unit) then
			local unitName = unit:GetUnitName()
			if
				X.IsSpecialName(unitName)
				or Fu.IsInRange(thinker, unit, 1600) and X.ControlledCreepKind(unit, unitName) ~= nil
			then
				list[#list + 1] = unit
			end
		end
	end
	return list
end
-- [SHy-ROAM] t= <hero> special-unit-cloud why=in-range|near|no-enemy|even|fight|retreat-hold desire= dist= range=
-- hp=<left>/<max> allies= enemies= base=<the distance rule> ownHp=: the bot picked an enemy Zeus's Nimbus (#526), once
-- per 5 s or when the rule changes. why=fight|retreat-hold: that cap lowered the desire (SpecialUnitRules.CloudDesire);
-- desire= is before team roam's own HP scaling (mode_team_roam_generic.lua scales a desire under 0.95 again).
-- [SHy-ROAM] t= <hero> special-unit-cloud-skip why=low-hp|fight|retreat-hold base= ownHp= allies= enemies= fight=
-- enemyHp= hold= dist=: a cap took the desire to 0 (game 216 fix), once per 5 s or when the reason changes.
-- [SHy-ROAM] t= <hero> cloud-result gone=yes|no secs= hpFirst= hpLast= hpMax=: when that Nimbus is gone, or 10 s after
-- the first pick. hpLast below hpFirst shows our hits landed; gone=yes well before its 30 s shows it was killed.
-- The inputs of SpecialUnitRules.CloudDesire. fightEnemies / fightEnemyHp: enemy heroes within attack range +
-- CLOUD_FIGHT_REACH of the bot, and the highest HP ratio among them. holdDesire: retreat's published desire
-- (mode_retreat_generic.lua bot._retreatFinalDesire) while a retreat hold runs: bot._retreatHeldDesire.startedAt,
-- set by DuelRules.WrapRetreat for DuelRules.HOLD_SECONDS (2 s). Without that hold code the field is nil and no hold
-- cap applies.
function X.CloudContext(hpRatio, attackRange, alliesNearLoc, enemiesNearLoc)
	local reach = attackRange + SpecialUnitRules.CLOUD_FIGHT_REACH
	local fightEnemies, fightEnemyHp = 0, 0
	for _, enemyHero in pairs(enemiesNearLoc) do
		if Fu.IsValidHero(enemyHero) and GetUnitToUnitDistance(bot, enemyHero) <= reach then
			fightEnemies = fightEnemies + 1
			fightEnemyHp = math.max(fightEnemyHp, Fu.GetHP(enemyHero))
		end
	end
	local holdDesire
	local held, last, now = bot._retreatHeldDesire, bot._retreatFinalDesire, DotaTime()
	if
		type(held) == "table"
		and held.startedAt ~= nil
		and now - held.startedAt <= 2
		and last ~= nil
		and now - last.t <= 1
	then
		holdDesire = last.d
	end
	return {
		hp = hpRatio,
		allies = #alliesNearLoc,
		enemies = #enemiesNearLoc,
		fightEnemies = fightEnemies,
		fightEnemyHp = fightEnemyHp,
		holdDesire = holdDesire,
	}
end
function X.LogCloudSkip(unit, why, base, ctx)
	local now = DotaTime()
	if why == bot._cloudSkipWhy and now < (bot._cloudSkipAt or -99) then
		return
	end
	bot._cloudSkipWhy = why
	bot._cloudSkipAt = now + 5
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit-cloud-skip why=%s base=%s ownHp=%.2f allies=%d enemies=%d fight=%d enemyHp=%.2f hold=%.2f dist=%.0f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			base,
			ctx.hp,
			ctx.allies,
			ctx.enemies,
			ctx.fightEnemies,
			ctx.fightEnemyHp,
			ctx.holdDesire or -1,
			GetUnitToUnitDistance(bot, unit)
		)
	)
end
-- #410: a Techies mine the bot hits (in attack range) or leaves (out of it), with the range used. 5 s per bot for each
-- verdict (two mines, one in range, would otherwise flip it every think). enemies: enemy heroes within 1600.
function X.LogMine(unit, desire, dist, attackRange, enemies)
	local now = DotaTime()
	local why = desire > 0 and "hit" or "out-of-range"
	bot._mineLogAt = bot._mineLogAt or {}
	if now < (bot._mineLogAt[why] or -99) then
		return
	end
	bot._mineLogAt[why] = now + 5
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit-mine why=%s desire=%.2f dist=%.0f range=%d enemies=%d hp=%.2f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			desire,
			dist,
			attackRange,
			enemies,
			Fu.GetHP(bot)
		)
	)
end
function X.LogCloudPick(unit, desire, why, allies, enemies, base, ownHp)
	local now = DotaTime()
	local pick = bot._cloudPick
	if pick == nil or pick.unit ~= unit then
		pick = { unit = unit, at = now, hpFirst = unit:GetHealth(), hpMax = unit:GetMaxHealth() }
		bot._cloudPick = pick
	end
	pick.hpLast = unit:GetHealth()
	if why == bot._cloudLogWhy and now < (bot._cloudLogAt or -99) then
		return
	end
	bot._cloudLogWhy = why
	bot._cloudLogAt = now + 5
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit-cloud why=%s desire=%.2f dist=%.0f range=%d hp=%d/%d allies=%d enemies=%d base=%s ownHp=%.2f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			desire,
			GetUnitToUnitDistance(bot, unit),
			bot:GetAttackRange(),
			unit:GetHealth(),
			unit:GetMaxHealth(),
			allies,
			enemies,
			base or why,
			ownHp or -1
		)
	)
end
-- A creep another hero controls (#14; maintainer, 2027-01-01: "yes those should have same rule" for Lifestealer's and
-- Enchantress's creeps as for a Helm of the Dominator or Holy Persuasion creep). What a bot reads on one was probed
-- in three all-bot games (2027-01-02, [SHy-CTRLCREEP], 4,778 unit lines; issue 14 and docs/BOT_API_RUNTIME.md):
--   - a Helm of the Dominator, Enchant or Holy Persuasion creep reads IsDominated() true, its controller's team and
--     his player ID (1,039 lines; no uncontrolled unit and no hero's own summon read true). A Helm also takes an
--     enemy's summon (a boar, a hawk, an eidolon), which then reads the same;
--   - modifier_dominated, which this rule asked for before, was on no unit; modifier_chen_holy_persuasion was on
--     every persuaded creep, and each of those read IsDominated() true as well;
--   - the enemy lane creep or neutral Lifestealer's Infest takes reads his team and his player ID but
--     IsDominated() false, and carries no modifier of his. A lane creep or neutral with a player ID and no
--     domination was only ever his host; nobody's creep reads -1. His own lane creep as host mostly keeps -1 (6 of
--     9 older lines, 2026-12): then it reads like any lane creep, cannot be told and stays out.
-- So: a lane creep or neutral (by name) with a player ID, or any other creep that reads IsDominated(). One engine
-- call per unit. Returns "dominated", "host" or nil.
X.CONTROLLED_NAME_PARTS = { "creep_goodguys", "creep_badguys", "goodguys_siege", "badguys_siege", "npc_dota_neutral_" }
local controlledNameCache = {}
function X.IsLaneOrNeutralName(unitName)
	local answer = controlledNameCache[unitName]
	if answer == nil then
		answer = false
		for _, part in ipairs(X.CONTROLLED_NAME_PARTS) do
			if string.find(unitName, part, 1, true) then
				answer = true
				break
			end
		end
		controlledNameCache[unitName] = answer
	end
	return answer
end
function X.ControlledCreepKind(unit, unitName)
	if X.IsLaneOrNeutralName(unitName) then
		local playerId = unit:GetPlayerID()
		if type(playerId) ~= "number" or playerId < 0 then
			return nil
		end
		return unit:IsDominated() and "dominated" or "host"
	end
	if unit:IsDominated() and unit:IsCreep() then
		return "dominated"
	end
	return nil
end
-- [SHy-ROAM] t= <hero> special-unit-controlled why=dominated|host name= pid=<the controller's player ID>
-- owner=<his hero> dist= range= hp=<left>/<max>: the bot picked an enemy's controlled creep in attack range (desire
-- 0.5), once per 5 s per creep. why=host with an owner other than Lifestealer would show the host test is wrong.
function X.LogControlledCreep(unit, unitName, why)
	local now = DotaTime()
	if unit == bot._controlledLogUnit and now < (bot._controlledLogAt or -99) then
		return
	end
	bot._controlledLogUnit = unit
	bot._controlledLogAt = now + 5
	local playerId = unit:GetPlayerID()
	local okOwner, ownerName = pcall(GetSelectedHeroName, playerId)
	local owner = okOwner and type(ownerName) == "string" and (string.gsub(ownerName, "npc_dota_hero_", "")) or "?"
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit-controlled why=%s name=%s pid=%s owner=%s dist=%.0f range=%d hp=%d/%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			(string.gsub(unitName, "npc_dota_", "")),
			tostring(playerId),
			owner,
			GetUnitToUnitDistance(bot, unit),
			bot:GetAttackRange(),
			unit:GetHealth(),
			unit:GetMaxHealth()
		)
	)
end
function X.ThinkCloudResult()
	local pick = bot._cloudPick
	if pick == nil then
		return
	end
	local unit = pick.unit
	-- A handle of a removed unit may throw instead of reading dead: that counts as gone too.
	local okAlive, alive = pcall(function()
		return not unit:IsNull() and unit:IsAlive()
	end)
	local gone = unit == nil or not okAlive or not alive
	if not gone and DotaTime() < pick.at + 10 then
		return
	end
	bot._cloudPick = nil
	if not gone then
		pick.hpLast = unit:GetHealth()
	end
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s cloud-result gone=%s secs=%.1f hpFirst=%d hpLast=%d hpMax=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			gone and "yes" or "no",
			DotaTime() - pick.at,
			pick.hpFirst or -1,
			pick.hpLast or -1,
			pick.hpMax or -1
		)
	)
end
-- [SHy-ROAM] t= <hero> special-unit-hit unit=<the unit's name> why=<the rule, - when it names none> desire= dist=
-- hp=<the unit's, 0 to 1>: the bot's attack target is the special unit the desire call just picked, so the pick is
-- more than a desire (#543: a log can show that bots still hit wards, Tombstones, serpent wards and summons). At most
-- every HIT_LOG_EVERY seconds per bot and unit name. Team roam calls it right after GetDesire.
X.HIT_LOG_EVERY = 10
function X.LogHit(unit, desire)
	if type(desire) ~= "number" or desire <= 0 then
		return
	end
	local target = unit.special_unit_target
	if target == nil or target:IsNull() or not target:IsAlive() or unit:GetAttackTarget() ~= target then
		return
	end
	local name = target:GetUnitName()
	local now = DotaTime()
	unit._specialHitLogAt = unit._specialHitLogAt or {}
	if now < (unit._specialHitLogAt[name] or -99) then
		return
	end
	unit._specialHitLogAt[name] = now + X.HIT_LOG_EVERY
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit-hit unit=%s why=%s desire=%.2f dist=%d hp=%.2f",
			now,
			(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
			name,
			tostring(unit._specialUnitWhy or "-"),
			desire,
			GetUnitToUnitDistance(unit, target),
			target:GetHealth() / math.max(1, target:GetMaxHealth())
		)
	)
end
function X.GetDesire(thinkingBot)
	-- bot was set after these four reads, so they described the previous caller (nil at first).
	bot = thinkingBot
	pcall(X.ThinkCloudResult)
	-- Which rule set the desire, for team roam's outnumbered cap (the serpent ward escape is exempt: it is an escape).
	bot._specialUnitWhy = nil
	local hpRatio = Fu.GetHP(bot)
	local isRetreating = Fu.IsRetreating(bot)
	local isRealInvisible = Fu.IsRealInvisible(bot)
	local isGoingOnSomeone = Fu.IsGoingOnSomeone(bot)
	if Fu.CanNotUseAction(bot) or bot:IsDisarmed() then
		return 0
	end
	bot.special_unit_target = nil
	bot._tombstonePriority = false
	bot._tombstoneHitsLeft = nil
	local health = bot:GetHealth()
	local botHpRatio = hpRatio
	local botLocation = bot:GetLocation()
	local attackRange = bot:GetAttackRange()
	local alliesNearLoc = Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
	local enemiesNearLoc = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600)
	local nearbyAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	local nearbyEnemies = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	local botTarget = Fu.GetProperTarget(bot)
	local botName = bot:GetUnitName()
	-- One walk over the enemy units for the whole call (#543); the helpers below take the short list.
	local candidates = X.SpecialCandidates(bot)
	-- Escape Shadow Shaman serpent ward traps (self or ally) before other specials.
	-- Below teamfight priority; above creeps when no enemy hero is nearby.
	do
		local snakeDesire, snakeTarget = X.GetSerpentWardEscapeDesire(bot, attackRange, nearbyEnemies, candidates)
		if snakeDesire > 0 and Fu.IsValid(snakeTarget) then
			bot.special_unit_target = snakeTarget
			bot._specialUnitWhy = "serpent-escape"
			return snakeDesire
		end
	end
	-- Deward: revealed enemy obs/sentry under ally true sight.
	do
		local wardDesire, wardTarget = X.GetDewardDesire(bot, attackRange, enemiesNearLoc, candidates)
		if wardDesire > 0 and Fu.IsValid(wardTarget) then
			bot.special_unit_target = wardTarget
			-- Team roam scales a ward by HP and drops it under retreat (#165, RoamRules.WardDesire).
			bot._specialUnitWhy = "ward"
			return wardDesire
		end
	end
	-- Undying's Tombstone first when it is close, nearly dead or our heroes stand in it (#185): before the loop, so a
	-- zombie or another unit earlier in the list can't return first. Team roam keeps this desire uncapped.
	-- tombstoneWhy / tombstoneFallback: the fight rule turned the priority down (#185); the loop below then uses this
	-- desire for the Tombstone instead of its old even-fight one.
	local tombstoneWhy, tombstoneFallback
	do
		local tombstoneDesire, tombstone, tombstoneHits, fallback, why =
			X.GetTombstonePriorityDesire(bot, isRetreating, hpRatio, attackRange, candidates)
		tombstoneWhy, tombstoneFallback = why, fallback or 0
		if tombstoneDesire > 0 and Fu.IsValid(tombstone) then
			bot.special_unit_target = tombstone
			bot._tombstonePriority = true
			-- Team roam exempts a nearly dead one from its outnumbered cap (RoamRules.SpecialUnitCapExempt).
			bot._tombstoneHitsLeft = tombstoneHits
			return tombstoneDesire
		end
	end
	for _, unit in ipairs(candidates) do
		-- The range first: Fu.CanBeAttacked is some 15 engine calls (#543).
		if Fu.IsValid(unit) and Fu.IsInRange(bot, unit, 1600) and Fu.CanBeAttacked(unit) then
			bot.special_unit_target = unit
			local unitName = unit:GetUnitName()
			local botDamage = X.GetUnitAttackDamageWithinTime(bot, 8.0)
			local unitHpRatio = Fu.GetHP(unit)
			local unitLocation = unit:GetLocation()
			local isInAttackRange = GetUnitToUnitDistance(bot, unit) <= attackRange
			if string.find(unitName, "rattletrap_cog") then
				if string.find(botName, "rattletrap") and isInAttackRange then
					if isGoingOnSomeone then
						if
							Fu.IsValidHero(botTarget)
							and Fu.CanCastOnNonMagicImmune(botTarget)
							and Fu.IsInRange(bot, botTarget, 800)
							and not Fu.IsInRange(bot, botTarget, 400)
							and not (Fu.IsInRange(bot, botTarget, 800) and Fu.IsChasingTarget(bot, botTarget))
						then
							local lineDistance = PointToLineDistance(botLocation, botTarget:GetLocation(), unitLocation)
							if lineDistance ~= nil and lineDistance.within and lineDistance.distance <= 185 then
								return 2
							end
						end
					end
					if isRetreating and isRealInvisible then
						for _, enemyHero in pairs(enemiesNearLoc) do
							if
								Fu.IsValidHero(enemyHero)
								and Fu.IsInRange(bot, enemyHero, 800)
								and not Fu.IsInRange(bot, botTarget, 400)
								and Fu.IsChasingTarget(enemyHero, bot)
							then
								local lineDistance =
									PointToLineDistance(botLocation, botTarget:GetLocation(), unitLocation)
								if lineDistance ~= nil and lineDistance.within and lineDistance.distance <= 185 then
									return 2
								end
							end
						end
					end
				else
					local cogsNearby = Fu.GetPowerCogsCountInLoc(botLocation, 1000)
					local cogsInRing = Fu.GetPowerCogsCountInLoc(botLocation, 216)
					if #nearbyEnemies >= 1 then
						local closeEnemies = Fu.GetEnemiesNearLoc(botLocation, 800)
						if cogsNearby == 8 and cogsInRing >= 4 and isInAttackRange then
							if
								#closeEnemies == 0
								or isGoingOnSomeone
								or isRetreating and not isRealInvisible and #closeEnemies >= 1
								or #alliesNearLoc < #enemiesNearLoc
							then
								return 0.95
							else
								return 0.55
							end
						end
					end
					if #enemiesNearLoc == 0 then
						if cogsNearby == 8 and cogsInRing >= 4 and isInAttackRange then
							return 0.90
						else
							if
								bot:GetTeam() ~= unit:GetTeam()
								and Fu.IsInRange(bot, unit, attackRange + 350)
								and not Fu.IsInLaningPhase()
							then
								return 0.75
							else
								return 0.50
							end
						end
					end
				end
			end
			if bot:GetTeam() ~= unit:GetTeam() then
				-- Zeus's Nimbus (#526; maintainer, 2026-12-20: "bots do not try to destroy zeus nimbus. the priority is
				-- similar to roshan banner"). Game data (datafeed hero_id=22, zuus_cloud): 30 s, a Lightning Bolt every
				-- 2.5 s on enemies within 450, 8 hit pips, 125 gold. The Banner's desires below; the old rule (0.7 at
				-- most, only when not outnumbered) left it alone. A melee bot walks into the 450 radius to hit it.
				if string.find(unitName, "zeus_cloud") then
					-- Game 216 fix: own HP, the fight and a retreat hold cap it (SpecialUnitRules.CloudDesire).
					local cloudBase
					if Fu.IsInRange(bot, unit, attackRange) then
						cloudBase = "in-range"
					elseif Fu.IsInRange(bot, unit, attackRange + 200) then
						cloudBase = "near"
					elseif #nearbyEnemies == 0 then
						cloudBase = "no-enemy"
					elseif #alliesNearLoc >= #enemiesNearLoc then
						cloudBase = "even"
					end
					if cloudBase ~= nil then
						local cloudCtx = X.CloudContext(hpRatio, attackRange, alliesNearLoc, enemiesNearLoc)
						local cloudDesire, cloudWhy, cloudCut = SpecialUnitRules.CloudDesire(cloudBase, cloudCtx)
						if cloudDesire > 0 then
							pcall(
								X.LogCloudPick,
								unit,
								cloudDesire,
								cloudWhy,
								#alliesNearLoc,
								#enemiesNearLoc,
								cloudBase,
								hpRatio
							)
							return cloudDesire
						end
						if cloudCut then
							pcall(X.LogCloudSkip, unit, cloudWhy, cloudBase, cloudCtx)
						end
					end
				end
				-- A Techies land mine: hit it only from where the bot stands (#410, SpecialUnitRules.MineDesire).
				if string.find(unitName, "land_mine", 1, true) then
					local mineDist = GetUnitToUnitDistance(bot, unit)
					local mineDesire = SpecialUnitRules.MineDesire(mineDist, attackRange)
					pcall(X.LogMine, unit, mineDesire, mineDist, attackRange, #nearbyEnemies)
					if mineDesire > 0 then
						return mineDesire
					end
				elseif
					string.find(unitName, "juggernaut_healing_ward")
					or string.find(unitName, "roshans_banner")
					or string.find(unitName, "ignis_fatuus")
				then
					if Fu.IsInRange(bot, unit, attackRange) then
						return 1
					end
					if Fu.IsInRange(bot, unit, attackRange + 200) then
						return RemapValClamped(hpRatio, 0.1, 0.9, 0, 0.96)
					end
					if #nearbyEnemies == 0 then
						return RemapValClamped(hpRatio, 0.2, 0.9, 0, 0.9)
					end
					if #alliesNearLoc >= #enemiesNearLoc then
						return RemapValClamped(hpRatio, 0.2, 0.9, 0, 0.7)
					end
				end
				if string.find(unitName, "siege") then
					if #nearbyEnemies == 0 and Fu.GetDistanceFromAncient(bot, false) < 3000 then
						return 0.5
					end
				end
				if
					string.find(unitName, "shadow_shaman_ward")
					or string.find(unitName, "invoker_forged_spirit")
					or string.find(unitName, "venomancer_plague_ward")
					or string.find(unitName, "clinkz_skeleton_archer")
				then
					if hpRatio > 0.7 and Fu.IsInRange(bot, unit, attackRange) then
						if #enemiesNearLoc == 0 then
							return RemapValClamped(hpRatio, 0.3, 0.9, 0, 0.75)
						end
						if #alliesNearLoc >= #enemiesNearLoc then
							return 0.4
						end
					end
					if hpRatio < 0.7 and Fu.IsStuck(bot) then
						return RemapValClamped(hpRatio, 0.2, 0.8, 0.7, 0.3)
					end
					local attackingUnits = X.GetUnitTypeAttackingBot(botLocation, 1600, unitName)
					local unitsDamage = X.GetTotalAttackDamage(attackingUnits, 8.0)
					botDamage = X.GetUnitAttackDamageWithinTime(bot, 5.0)
					if not Fu.IsInTeamFight(bot, 900) and not (isRetreating and isRealInvisible) then
						if
							unitsDamage < health
							or Fu.IsInRange(bot, unit, attackRange)
								and not Fu.IsInRange(bot, unit, unit:GetAttackRange())
						then
							return 0.31
						end
					end
				end
				if string.find(unitName, "pugna_nether_ward") then
					if Fu.IsInRange(bot, unit, attackRange + 150) then
						if
							isGoingOnSomeone
								and Fu.IsValidHero(botTarget)
								and Fu.IsInRange(bot, botTarget, attackRange - 130)
								and Fu.GetHP(botTarget) < 0.5
							or X.IsBeingAttackedByHero(bot) and botHpRatio < 0.5
						then
							return 0.35
						else
							if not X.IsBeingAttackedByHero(bot) then
								return 0.60
							end
						end
					else
						return 0.35
					end
				end
				-- Weaver's Swarm beetles are team roam's own rule now (#602, bots/lib/systems/swarm_beetle.lua): only on our
				-- heroes in reach and only when safe. This rule took any beetle within 1600, next to enemy heroes too.
				if string.find(unitName, "grimstroke_ink_creature") or string.find(unitName, "tidehunter_anchor") then
					if #enemiesNearLoc == 0 then
						return 0.9
					end
					if
						isGoingOnSomeone
							and Fu.IsValidHero(botTarget)
							and Fu.IsInRange(bot, botTarget, attackRange - 130)
							and Fu.GetHP(botTarget) < 0.5
						or X.IsBeingAttackedByHero(bot) and botHpRatio < 0.5
					then
						return 0.35
					end
					if not X.IsHeroWithinRadius(enemiesNearLoc, attackRange - 130) then
						return 0.96
					end
					if not X.IsBeingAttackedByHero(bot) then
						return 0.8
					else
					end
				end
				if string.find(unitName, "gyrocopter_homing_missile") then
					if
						not Fu.IsInTeamFight(bot, 900)
						and isInAttackRange
						and not (isRetreating and isRealInvisible)
					then
						if not Fu.IsRunning(unit) or not Fu.IsInRange(bot, unit, 250) then
							return 0.9
						end
					end
				end
				if string.find(unitName, "lone_druid_bear") or string.find(unitName, "npc_dota_brewmaster") then
					if #alliesNearLoc >= 2 and #nearbyAllies > #nearbyEnemies then
						return 0.45
					end
					if not X.IsUnitAfterUnit(unit, bot) then
						return BOT_ACTION_DESIRE_HIGH
					end
					if unitHpRatio < 0.25 then
						if X.IsUnitAfterUnit(unit, bot) then
							return RemapValClamped(botHpRatio, 0.25, 0.9, 0.2, 0.9)
						else
							return 0.45
						end
					end
				end
				-- A creep another hero controls (#14): Helm of the Dominator, Enchant, Holy Persuasion, Infest's host.
				local controlledWhy = X.ControlledCreepKind(unit, unitName)
				if controlledWhy ~= nil or string.find(unitName, "visage_familiar") then
					local unitDamage = X.GetUnitAttackDamageWithinTime(unit, 5.5)
					botDamage = X.GetUnitAttackDamageWithinTime(bot, 5.0)
					if
						not Fu.IsInTeamFight(bot, 1200)
						and not (isRetreating and not isRealInvisible)
						and isInAttackRange
						and botDamage > unitHpRatio
						and unitDamage < health
					then
						if controlledWhy ~= nil then
							pcall(X.LogControlledCreep, unit, unitName, controlledWhy)
						end
						return 0.5
					end
				end
				if
					string.find(unitName, "lycan_wolf")
					or string.find(unitName, "eidolon")
					or string.find(unitName, "beastmaster_boar")
					or string.find(unitName, "beastmaster_greater_boar")
					or string.find(unitName, "furion_treant")
					or string.find(unitName, "broodmother_spiderling")
					or string.find(unitName, "skeleton_warrior")
				then
					local attackingUnits = X.GetUnitTypeAttackingBot(botLocation, 1600, unitName)
					local unitsDamage = X.GetTotalAttackDamage(attackingUnits, 4.0)
					local unitsHealth = X.GetTotalUnitHealth(attackingUnits)
					botDamage = X.GetUnitAttackDamageWithinTime(bot, 4.0)
					if
						not Fu.IsInTeamFight(bot, 1200)
						and isInAttackRange
						and botDamage > unitsHealth
						and unitsDamage < health
					then
						return RemapValClamped(botHpRatio, 0.25, 0.9, 0.2, 0.5)
					end
				end
				if string.find(unitName, "observer_wards") or string.find(unitName, "sentry_wards") then
					-- A ward GetDewardDesire did not take (#165, game 276 29:21): this fallback returned 1.15 in attack
					-- range (0.95 outside) with no HP check, right after the deward rules said skip (skip why=hero,
					-- skip-low-hp, skip-outnumbered), and pulled Techies and Io out of retreat at 13% HP. It now asks the
					-- same deward rules (X.DewardJudge; the ward they just judged keeps that verdict) and falls through
					-- to the next unit when they say no.
					if X.HasTrueSightNear(unit:GetLocation()) then
						local judged = bot._dewardJudged
						local wardDesire, wardWhy
						if judged ~= nil and judged.unit == unit then
							wardDesire, wardWhy = judged.desire, judged.why
						else
							wardDesire, wardWhy =
								X.DewardJudge(bot, unit, GetUnitToUnitDistance(bot, unit), attackRange, enemiesNearLoc)
						end
						if wardDesire > 0 then
							bot._specialUnitWhy = "ward"
							return wardDesire
						end
						X.LogWardSkip(bot, unit, "deward-skip", wardWhy, botHpRatio)
					end
				end
				if string.find(unitName, "phoenix_sun") then
					if
						(#alliesNearLoc >= #enemiesNearLoc or Fu.WeAreStronger(bot, 1600))
						and not bot:HasModifier("modifier_phoenix_fire_spirit_burn")
						and not isRetreating
					then
						local alliesNearUnit = Fu.GetAlliesNearLoc(unit:GetLocation(), 900)
						if Fu.IsInRange(bot, unit, attackRange + 200) and #alliesNearUnit >= 2 then
							return 1.2
						end
						if Fu.IsInRange(bot, unit, attackRange + 300) and #alliesNearUnit >= 2 then
							return 1.1
						end
						if Fu.IsInRange(bot, unit, attackRange + 400) then
							return RemapValClamped(hpRatio, 0.2, 0.9, 0.4, 0.97)
						end
						return RemapValClamped(hpRatio, 0.2, 0.9, 0, 0.9)
					end
				end
				if string.find(unitName, "tombstone") and tombstoneWhy ~= nil then
					-- With enemies in the fight and a slow kill or a teamfight spell ready (SpecialUnitRules).
					if tombstoneFallback > 0 then
						return tombstoneFallback
					end
				elseif string.find(unitName, "tombstone") then
					if #nearbyAllies >= #nearbyEnemies and not isRetreating then
						if Fu.IsInRange(bot, unit, attackRange + 200) then
							return RemapValClamped(hpRatio, 0.25, 0.9, 0.4, 0.96)
						end
						return 0.56
					end
				end
				if string.find(unitName, "undying_zombie") then
					if #nearbyAllies >= #nearbyEnemies and not isRetreating then
						if isInAttackRange then
							return 0.6
						end
						return 0.25
					end
				end
				if string.find(unitName, "warlock_golem") then
					botDamage = X.GetUnitAttackDamageWithinTime(bot, 5)
					local unitDamage = X.GetUnitAttackDamageWithinTime(unit, 5)
					if not Fu.IsInTeamFight(bot, 1600) and #nearbyAllies >= #nearbyEnemies then
						local canWinTrade = botDamage > unitHpRatio and unitDamage * 1.2 < botHpRatio
						if Fu.IsInRange(bot, unit, attackRange + 300) then
							if not X.IsUnitAfterUnit(unit, bot) or X.IsUnitAfterUnit(unit, bot) and canWinTrade then
								return 0.35
							else
								return 0.25
							end
						else
							if not X.IsUnitAfterUnit(unit, bot) or X.IsUnitAfterUnit(unit, bot) and canWinTrade then
								return 0.25
							end
						end
					end
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- The nearest attackable enemy Tombstone within range, and its hits left (SpecialUnitRules.TombstoneHitsLeft).
function X.NearestTombstone(unit, range, candidates)
	local best, bestDist = nil, range
	for _, enemy in pairs(candidates or GetUnitList(UNIT_LIST_ENEMIES)) do
		if
			Fu.IsValid(enemy)
			and string.find(enemy:GetUnitName(), "npc_dota_unit_tombstone")
			and Fu.CanBeAttacked(enemy)
		then
			local dist = GetUnitToUnitDistance(unit, enemy)
			if dist <= bestDist then
				best, bestDist = enemy, dist
			end
		end
	end
	if best == nil then
		return nil
	end
	return best, bestDist, SpecialUnitRules.TombstoneHitsLeft(best:GetHealth(), best:GetMaxHealth())
end
-- Initiator spells that keep a hero in the fight instead of on the Tombstone (#185), besides any ready ultimate. From
-- the repo's initiator list (bots/lib/systems/utils.lua initiatorRequirements: Axe, Enigma, Earthshaker, Invoker, Sand
-- King, Troll Warlord): their initiation is the ultimate (Black Hole, Echo Slam, Epicenter, Battle Trance), except
-- Axe's Berserker's Call, a basic spell. Ultimates that are no teamfight spell and nearly always castable don't count.
local INITIATOR_SPELLS = { axe_berserkers_call = true }
local NOT_TEAMFIGHT_ULTIMATES = { invoker_invoke = true, rubick_spell_steal = true }
-- A teamfight spell ready: a trained, non-passive ultimate or an INITIATOR_SPELLS spell, off cooldown with the mana.
function X.TeamfightSpellReady(unit)
	for slot = 0, 5 do
		local ability = unit:GetAbilityInSlot(slot)
		if ability ~= nil and not ability:IsNull() and ability:IsTrained() and not ability:IsPassive() then
			local name = ability:GetName()
			local counts = INITIATOR_SPELLS[name] or ability:IsUltimate() and not NOT_TEAMFIGHT_ULTIMATES[name]
			if counts and ability:IsFullyCastable() then
				return true, name
			end
		end
	end
	return false, nil
end
-- [SHy-ROAM] t= <hero> special-unit unit=tombstone hits-left= hp= maxHp= dist= allies= enemies= prio= desire=
-- why= hitters= fight=
-- allies: allied heroes within the Tombstone's radius (the bot too); enemies: enemy heroes within 1600 of the bot;
-- why: why the fight rule turned the priority down (slow-kill | teamfight-ready, else -); hitters: allied heroes within
-- 700 of it; fight: enemy heroes within 1200 of the bot. Once per 3s per bot, or when the priority or the hits change.
function X.LogTombstone(unit, hitsLeft, tombstone, dist, alliesInRadius, enemiesNear, priority, desire, why, fight)
	local key = tostring(priority) .. ":" .. hitsLeft .. ":" .. tostring(why)
	if unit._tombstoneLogKey == key and DotaTime() < (unit._tombstoneLogAt or -999) then
		return
	end
	unit._tombstoneLogKey = key
	unit._tombstoneLogAt = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit unit=tombstone hits-left=%d hp=%d maxHp=%d dist=%d allies=%d enemies=%d prio=%s desire=%.2f why=%s hitters=%d fight=%d spell=%s",
			DotaTime(),
			(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
			hitsLeft,
			tombstone:GetHealth(),
			tombstone:GetMaxHealth(),
			dist,
			alliesInRadius,
			enemiesNear,
			priority and "yes" or "no",
			desire,
			why or "-",
			fight and fight.hitters or -1,
			fight and fight.enemies or -1,
			fight and fight.spell or "-"
		)
	)
end
-- The fight around a Tombstone for SpecialUnitRules.TombstonePriority (enemies, hitters, teamfightReady, spell).
function X.TombstoneFight(unit, tombstone)
	local ready, spell = X.TeamfightSpellReady(unit)
	return {
		enemies = #(unit:GetNearbyHeroes(SpecialUnitRules.TOMBSTONE_FIGHT_RANGE, true, BOT_MODE_NONE) or {}),
		hitters = #(Fu.GetAlliesNearLoc(tombstone:GetLocation(), SpecialUnitRules.TOMBSTONE_HITTER_RANGE) or {}),
		teamfightReady = ready,
		spell = spell,
	}
end
-- Tombstone priority (SpecialUnitRules.TombstoneDesire): returns the desire, the Tombstone and its hits left in the
-- priority case, else 0 (and, when the fight rule turned it down, nil, nil, the desire to use instead and why) (the old even-fight rule in the loop below handles the rest). Logs every Tombstone within 1600.
function X.GetTombstonePriorityDesire(unit, isRetreating, hpRatio, attackRange, candidates)
	local tombstone, dist, hitsLeft = X.NearestTombstone(unit, 1600, candidates)
	if tombstone == nil then
		return 0
	end
	local alliesInRadius = #(Fu.GetAlliesNearLoc(tombstone:GetLocation(), SpecialUnitRules.TOMBSTONE_RADIUS) or {})
	local alliesNear = #(unit:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {})
	local enemiesNear = #(unit:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {})
	local fight = X.TombstoneFight(unit, tombstone)
	local desire, priority, why = SpecialUnitRules.TombstoneDesire(
		dist,
		attackRange,
		hitsLeft,
		alliesInRadius,
		alliesNear,
		enemiesNear,
		isRetreating,
		hpRatio,
		fight
	)
	X.LogTombstone(unit, hitsLeft, tombstone, dist, alliesInRadius, enemiesNear, priority, desire, why, fight)
	if priority then
		return desire, tombstone, hitsLeft
	end
	if why ~= nil then
		return 0, nil, nil, desire, why
	end
	return 0
end
-- The Tombstone within 1600 when it is the priority case (SpecialUnitRules.TombstonePriority), its distance and hits
-- left, or nil. Read fresh (no log, no bot field): team roam's last-hit snipe asks before SpecialUnits.GetDesire runs.
function X.PriorityTombstone(unit, isRetreating, hpRatio)
	local tombstone, dist, hitsLeft = X.NearestTombstone(unit, 1600)
	if tombstone == nil then
		return nil
	end
	local alliesInRadius = #(Fu.GetAlliesNearLoc(tombstone:GetLocation(), SpecialUnitRules.TOMBSTONE_RADIUS) or {})
	local fight = X.TombstoneFight(unit, tombstone)
	if SpecialUnitRules.TombstonePriority(dist, hitsLeft, alliesInRadius, isRetreating, hpRatio, fight) then
		return tombstone, dist, hitsLeft
	end
	return nil
end
-- A zombie-slowed bot (mode_outpost_generic.lua) hits a nearly dead Tombstone close by instead of running: the
-- Tombstone, its distance and hits left, or nil.
function X.TombstoneToHitWhenSlowed(unit)
	local tombstone, dist, hitsLeft = X.NearestTombstone(unit, SpecialUnitRules.TOMBSTONE_SLOW_HIT_RANGE)
	if tombstone ~= nil and SpecialUnitRules.TombstoneHitWhenSlowed(dist, hitsLeft) then
		return tombstone, dist, hitsLeft
	end
	return nil
end
function X.Think(unit)
	local thinkingUnit = unit or bot
	if thinkingUnit == nil or Fu.CanNotUseAction(thinkingUnit) then
		return
	end
	local target = thinkingUnit.special_unit_target
	if Fu.IsValid(target) and not thinkingUnit:IsDisarmed() then
		thinkingUnit:Action_AttackUnit(target, true)
		return
	end
end
function X.IsUnitAfterUnit(unit, target)
	return unit:GetAttackTarget() == target or Fu.IsChasingTarget(unit, target)
end
function X.GetTotalAttackDamage(units, duration)
	local totalDamage = 0
	for _, unit in pairs(units) do
		if Fu.IsValid(unit) then
			totalDamage = totalDamage + unit:GetAttackDamage() * unit:GetAttackSpeed() * duration
		end
	end
	return totalDamage
end
function X.GetUnitTypeAttackingBot(location, radius, unitName)
	local matchingUnits = {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES)) do
		if
			Fu.IsValid(unit)
			and unit:GetUnitName() == unitName
			and GetUnitToLocationDistance(unit, location) <= radius
			and (unit:GetAttackTarget() == bot or Fu.IsChasingTarget(unit, bot))
		then
			table.insert(matchingUnits, unit)
		end
	end
	return matchingUnits
end
function X.GetUnitAttackDamageWithinTime(unit, duration)
	return unit:GetAttackDamage() * unit:GetAttackSpeed() * duration
end
function X.GetTotalUnitHealth(units)
	local totalHealth = 0
	for i = 1, #units do
		totalHealth = totalHealth + units[i]:GetHealth()
	end
	return totalHealth
end
function X.IsBeingAttackedByHero(unit)
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMIES)) do
		if Fu.IsValidHero(enemyHero) and enemyHero:GetAttackTarget() == unit then
			return true
		end
	end
	return false
end
function X.IsHeroWithinRadius(heroes, radius)
	if Fu.IsValidHero(heroes[1]) and Fu.IsInRange(bot, heroes[1], radius) then
		return true
	end
	return false
end
-- Ally sentry / tower true sight radius (~925); use 1000 to match site.lua.
local TRUE_SIGHT_RADIUS = 1000

function X.IsThereSentry(loc)
	return X.HasTrueSightNear(loc)
end

function X.HasTrueSightNear(loc)
	local alliedWards = GetUnitList(UNIT_LIST_ALLIED_WARDS)
	for _, ward in pairs(alliedWards) do
		if
			ward ~= nil
			and ward:GetUnitName() == "npc_dota_sentry_wards"
			and GetUnitToLocationDistance(ward, loc) <= TRUE_SIGHT_RADIUS
		then
			return true
		end
	end
	local bot = GetBot()
	if bot ~= nil then
		local towers = bot:GetNearbyTowers(1600, false)
		for _, tower in ipairs(towers) do
			if GetUnitToLocationDistance(tower, loc) <= TRUE_SIGHT_RADIUS then
				return true
			end
		end
		-- Gem carriers grant true sight.
		local allies = GetUnitList(UNIT_LIST_ALLIED_HEROES)
		for _, ally in pairs(allies) do
			if Fu.IsValidHero(ally) and GetUnitToLocationDistance(ally, loc) <= TRUE_SIGHT_RADIUS then
				local gem = ally:FindItemSlot("item_gem")
				if gem >= 0 and gem <= 5 then
					return true
				end
			end
		end
	end
	return false
end

function X.IsEnemyWard(unit)
	if not Fu.IsValid(unit) then
		return false
	end
	local name = unit:GetUnitName()
	return string.find(name, "observer_wards") ~= nil or string.find(name, "sentry_wards") ~= nil
end

function X.IsSerpentWard(unit)
	if not Fu.IsValid(unit) then
		return false
	end
	return string.find(unit:GetUnitName(), "shadow_shaman_ward") ~= nil
end

function X.GetEnemySerpentWardsNear(loc, radius, candidates)
	local wards = {}
	for _, unit in pairs(candidates or GetUnitList(UNIT_LIST_ENEMIES)) do
		if X.IsSerpentWard(unit) and Fu.CanBeAttacked(unit) and GetUnitToLocationDistance(unit, loc) <= radius then
			wards[#wards + 1] = unit
		end
	end
	return wards
end

function X.IsHeroTrappedBySerpentWards(hero, candidates)
	if not Fu.IsValidHero(hero) or not hero:IsAlive() then
		return false, nil
	end
	local wards = X.GetEnemySerpentWardsNear(hero:GetLocation(), 420, candidates)
	local wardCount = #wards
	if wardCount <= 0 then
		return false, nil
	end
	local beingHit = false
	for _, ward in pairs(wards) do
		if ward:GetAttackTarget() == hero then
			beingHit = true
			break
		end
	end
	-- Mass Serpent Ward rings trap a hero; open a gap by killing one.
	if wardCount >= 3 or (wardCount >= 2 and (Fu.IsStuck(hero) or beingHit)) then
		return true, wards
	end
	return false, wards
end

-- The ward standing between the trapped hero and safety. Killing any other one
-- keeps the ring closed and the hero dies inside it.
function X.GetExitSerpentWard(wards, trapped)
	if wards == nil or trapped == nil then
		return nil
	end
	local from = trapped:GetLocation()
	local dest = Fu.GetTeamFountain()
	local best, bestLine = nil, 99999
	for _, ward in pairs(wards) do
		if Fu.IsValid(ward) and Fu.CanBeAttacked(ward) then
			local line = PointToLineDistance(from, dest, ward:GetLocation())
			local off = (line ~= nil and line.within) and line.distance or 99999
			if off < bestLine then
				bestLine = off
				best = ward
			end
		end
	end
	return best
end

function X.GetBestSerpentWardToKill(wards, bot, attackRange, trapped)
	local exitWard = X.GetExitSerpentWard(wards, trapped or bot)
	if exitWard ~= nil then
		return exitWard
	end
	if wards == nil or bot == nil then
		return nil
	end
	local best = nil
	local bestScore = -1
	local reach = (attackRange or bot:GetAttackRange()) + 450
	for _, ward in pairs(wards) do
		if Fu.IsValid(ward) and Fu.CanBeAttacked(ward) then
			local dist = GetUnitToUnitDistance(bot, ward)
			if dist <= math.max(reach, 900) then
				-- Prefer low HP and already in attack range so we open a gap fast.
				local inRangeBonus = dist <= (attackRange or bot:GetAttackRange()) + 50 and 200 or 0
				local score = inRangeBonus + (1200 - math.min(dist, 1200)) + (500 - math.min(ward:GetHealth(), 500))
				if score > bestScore then
					bestScore = score
					best = ward
				end
			end
		end
	end
	return best
end

function X.GetSerpentWardEscapeDesire(bot, attackRange, nearbyEnemyHeroes, candidates)
	if bot == nil or Fu.CanNotUseAction(bot) or bot:IsDisarmed() then
		return 0, nil
	end
	-- Team fights come first for an ally's trap. A bot trapped itself escapes even in a fight (game 034,
	-- 11:30: Axe in a Mass Serpent Ward ring during a fight killed some snakes, never left, died;
	-- datafeed: 10 wards, spawn radius 150, 2 hits each, 45s).
	local inFight = Fu.IsInTeamFight(bot, 1200)
	if inFight and not X.IsHeroTrappedBySerpentWards(bot, candidates) then
		return 0, nil
	end

	local enemyHeroCount = 0
	for _, hero in pairs(nearbyEnemyHeroes or {}) do
		if Fu.IsValidHero(hero) and not Fu.IsSuspiciousIllusion(hero) then
			enemyHeroCount = enemyHeroCount + 1
		end
	end

	local trapWards = nil
	local trapped = nil
	local selfTrapped, selfWards = X.IsHeroTrappedBySerpentWards(bot, candidates)
	if selfTrapped then
		trapWards = selfWards
		trapped = bot
	else
		for i = 1, #GetTeamPlayers(GetTeam()) do
			local ally = GetTeamMember(i)
			if
				ally ~= nil
				and ally ~= bot
				and ally:IsAlive()
				and not ally:IsIllusion()
				and GetUnitToUnitDistance(bot, ally) <= 1800
			then
				local allyTrapped, allyWards = X.IsHeroTrappedBySerpentWards(ally, candidates)
				if allyTrapped then
					trapWards = allyWards
					trapped = ally
					break
				end
			end
		end
	end

	if trapWards == nil then
		return 0, nil
	end

	local target = X.GetBestSerpentWardToKill(trapWards, bot, attackRange, trapped)
	if target == nil then
		return 0, nil
	end
	-- Remember the snake opening our own way out: when it dies, the item think walks the bot out
	-- through the gap (Usage.WalkOutOfSnakes in ability_item_usage_generic.lua).
	if trapped == bot then
		bot._snakeExitWard = target
		bot._snakeExitWardLoc = target:GetLocation()
		bot._snakeExitWardAt = DotaTime()
		if inFight then
			return 1.05, target
		end
	end

	-- No enemy heroes: kill a snake over creeps / farm.
	if enemyHeroCount == 0 then
		return 1.15, target
	end
	-- Enemy heroes around but not a teamfight: still open an escape if we can hit soon.
	if GetUnitToUnitDistance(bot, target) <= (attackRange or bot:GetAttackRange()) + 200 then
		return 0.98, target
	end
	if selfTrapped then
		return 0.96, target
	end
	-- Ally trap, need a short walk — still above creep clearing, below hard commits.
	return 0.95, target
end

function X.GetDewardDesire(bot, attackRange, nearbyEnemies, candidates)
	if bot == nil then
		return 0, nil
	end
	bot._dewardJudged = nil
	if Fu.CanNotUseAction(bot) or bot:IsDisarmed() then
		return 0, nil
	end
	local best = nil
	local bestDist = 99999
	local searchRange = math.max(1600, attackRange + 400)

	local function consider(unit)
		-- The ward's name (X.IsEnemyWard asks Fu.IsValid itself) before Fu.CanBeAttacked (#543).
		if not X.IsEnemyWard(unit) or not Fu.CanBeAttacked(unit) then
			return
		end
		if bot:GetTeam() == unit:GetTeam() then
			return
		end
		local dist = GetUnitToUnitDistance(bot, unit)
		if dist > searchRange then
			return
		end
		-- Already visible/attackable wards are fair game; also accept true-sight coverage.
		if not unit:CanBeSeen() and not X.HasTrueSightNear(unit:GetLocation()) then
			return
		end
		if dist < bestDist then
			bestDist = dist
			best = unit
		end
	end

	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_WARDS)) do
		consider(unit)
	end
	-- Some builds only surface revealed wards on UNIT_LIST_ENEMIES.
	if best == nil then
		for _, unit in pairs(candidates or GetUnitList(UNIT_LIST_ENEMIES)) do
			consider(unit)
		end
	end

	if best == nil then
		return 0, nil
	end
	local desire, why = X.DewardJudge(bot, best, bestDist, attackRange, nearbyEnemies)
	-- The special-unit loop's ward fallback reads this verdict for the same ward (#165).
	bot._dewardJudged = { unit = best, desire = desire, why = why }
	if desire > 0 then
		return desire, best
	end
	return 0, nil
end
-- The deward rules for one enemy ward: its desire, or 0 and why not (under-fire, the DewardSkip why, low-hp,
-- outnumbered). GetDewardDesire asks it for the nearest ward, the special-unit loop's fallback for any other (#165).
function X.DewardJudge(bot, ward, bestDist, attackRange, nearbyEnemies)
	local underFire = X.IsBeingAttackedByHero(bot) and #(nearbyEnemies or {}) > 1
	if underFire and bestDist > attackRange + 150 then
		return 0, "under-fire"
	end
	-- The way to the ward and what stands at it (#15, live game 183 9:30; deward_rules.lua): not past an enemy hero or
	-- across their side of our lane fight, not into their wave, not to a ward their heroes guard and outnumber us at.
	local okSkip, skipWhy = pcall(X.DewardSkip, bot, ward, bestDist, attackRange)
	if okSkip and skipWhy ~= nil then
		return 0, skipWhy
	end

	-- Game 036, 35:11-35:22: three of four Radiant deaths were hitting a ward at 1.10 with 5-33% HP
	-- and 5 enemies around (1.10-1.25 beats retreat and attack). Below 50% HP with 2+ enemy heroes
	-- near, or hit by a hero in the last 2s: leave the ward. Any enemy hero within 1200: at most
	-- 0.9, under attack (0.95) and the hard retreat (0.98).
	local hp = Fu.GetHP(bot)
	local foes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
	local function DewardLog(what, desire)
		if DotaTime() >= (bot._dewardLogAt or -999) then
			bot._dewardLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-DEWARD] t=%.0f %s %s desire=%.2f hp=%.2f foes=%d dist=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					what,
					desire,
					hp,
					#foes,
					bestDist
				)
			)
		end
	end
	if hp < 0.5 and (#foes >= 2 or bot:WasRecentlyDamagedByAnyHero(2.0)) then
		DewardLog("skip-low-hp", 0)
		return 0, "low-hp"
	end
	-- Game 037, t=1834: Lion hit a ward at the 0.90 cap with 92% HP and 4 enemy heroes near and
	-- died; 0.90 beat retreat (0.70 at that HP). 3+ enemy heroes within 1200, or more of them
	-- than us (this bot counted): leave the ward. A cap just under retreat would not do it,
	-- since the hard retreat only applies while attack/roam is the active mode.
	if #foes >= 1 then
		local alliesNear = #(Fu.GetAlliesNearLoc(bot:GetLocation(), 1200) or {})
		if #foes >= 3 or #foes > alliesNear then
			DewardLog("skip-outnumbered allies=" .. alliesNear, 0)
			return 0, "outnumbered"
		end
	end
	local desire = 0.95
	if bestDist <= attackRange + 50 then
		desire = 1.25
	elseif bestDist <= attackRange + 350 then
		desire = 1.1
	end
	-- Any other enemy hero near: 0.6, under retreat's 0.70 even with the engine's ~10% bonus for
	-- the active mode (an active 0.65 reads 0.71 in the log).
	if #foes >= 1 and desire > 0.6 then
		desire = 0.6
		DewardLog("capped-enemies-near", desire)
	end
	return desire, nil
end
-- [SHy-ROAM] t= <hero> special-unit-skip why=deward-skip|low-hp|retreat rule= unit= hp= dist=: a ward was not taken
-- (#165, game 276). why=deward-skip: the deward rules said no (rule= their why) to a ward the fallback had found;
-- why=low-hp / retreat: team roam's RoamRules.WardDesire (rule= retreat's desire). Once per ward and reason, else
-- every 5 s.
function X.LogWardSkip(thinkingBot, unit, why, rule, hp)
	local now = DotaTime()
	local valid = Fu.IsValid(unit)
	-- Keyed by the ward's handle, so two wards in reach do not print in turn every think.
	thinkingBot._wardSkipLog = thinkingBot._wardSkipLog or {}
	local key = valid and unit or "?"
	local last = thinkingBot._wardSkipLog[key]
	if last ~= nil and last.why == why and now < last.at + 5 then
		return
	end
	thinkingBot._wardSkipLog[key] = { why = why, at = now }
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s special-unit-skip why=%s rule=%s unit=%s hp=%.2f dist=%d",
			now,
			(string.gsub(thinkingBot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			tostring(rule or "-"),
			valid and unit:GetUnitName() or "?",
			hp or Fu.GetHP(thinkingBot),
			valid and math.floor(GetUnitToUnitDistance(thinkingBot, unit)) or -1
		)
	)
end
-- Why the bot should not walk to this enemy ward, or nil (deward_rules.lua Skip, #15 live game 183). Logs
-- [SHy-DEWARD] t= <hero> skip why=path-hero|path-front|creeps|hero dist= creeps=<theirs>/<ours> guards= allies=
-- at most every DewardRules.LOG_GAP s per bot.
function X.DewardSkip(thinkingBot, ward, dist, attackRange)
	local DewardRules = require(GetScriptDirectory() .. "/lib/systems/deward_rules")
	local wardLoc = ward:GetLocation()
	local okRisk, risk = pcall(require(GetScriptDirectory() .. "/lib/systems/walk_safety").Risk, thinkingBot, wardLoc)
	local enemyCreeps, ourCreeps = 0, 0
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if Fu.IsValid(creep) and GetUnitToLocationDistance(creep, wardLoc) <= DewardRules.CREEP_RADIUS then
			enemyCreeps = enemyCreeps + 1
		end
	end
	for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if Fu.IsValid(creep) and GetUnitToLocationDistance(creep, wardLoc) <= DewardRules.CREEP_RADIUS then
			ourCreeps = ourCreeps + 1
		end
	end
	local guards = 0
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToLocationDistance(enemy, wardLoc) <= (enemy:GetAttackRange() or 0) + DewardRules.HERO_PAD
		then
			guards = guards + 1
		end
	end
	local allies = #(Fu.GetAlliesNearLoc(thinkingBot:GetLocation(), 1200) or {})
	local why = DewardRules.Skip({
		dist = dist,
		attackRange = attackRange,
		heroHit = thinkingBot:WasRecentlyDamagedByAnyHero(2.0),
		risk = okRisk and risk or nil,
		enemyCreeps = enemyCreeps,
		ourCreeps = ourCreeps,
		guards = guards,
		allies = math.max(1, allies),
	})
	if why ~= nil and DotaTime() >= (thinkingBot._dewardSkipLogAt or -999) then
		thinkingBot._dewardSkipLogAt = DotaTime() + DewardRules.LOG_GAP
		pcall(
			print,
			string.format(
				"[SHy-DEWARD] t=%.0f %s skip why=%s dist=%d creeps=%d/%d guards=%d allies=%d",
				DotaTime(),
				(string.gsub(thinkingBot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				math.floor(dist or 0),
				enemyCreeps,
				ourCreeps,
				guards,
				allies
			)
		)
	end
	return why
end
-- Kiting (#72; user request 2026-11-17, global helper since game 063): a ranged bot that is attacking steps away
-- from a melee unit hitting it between its own attacks, instead of standing still. Kinds:
--   hero    a melee hero (attack mode: our target, on us, chasing us or close; other modes: hitting us)
--   lane    a melee lane creep hitting us (laning, farming a lane, pushing)
--   jungle  a melee neutral hitting us (jungling)
-- Only inside the safe window between attacks (bots/lib/systems/kite_rules.lua: never cuts a wind-up, skipped when
-- attacks are too fast), and the step keeps the bot's attack target in range. No step while a last hit is due
-- before the step and the next attack are over. The override attack mode calls X.TryKite from its Think; every
-- other mode goes through X.TryKiteInAttack, the per-think hook in ability_item_usage_generic.lua.
-- The step away (kinds hero, lane, jungle) is off since 2026-12-24 (KiteRules.AWAY_STEP_ON): both callers reach
-- X.KiteStep, which gives no step and prints [SHy-KITE] kite-off. The chase step (kind chase) is unchanged.
local KiteRules = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
local KITE_KINDS = { "hero", "lane", "jungle", "chase" }
-- Result of the kiting: does it help? One sample per attack cycle and kind: after a step ("steps"), or when the
-- same situation came up and the bot did not step ("base", the baseline, with why it did not: fast attacks, no
-- room for a step, a last hit due, a blocked spot). Once the attacker's next attack could have landed (its seconds
-- per attack, or ours if longer, + 0.1s): was the bot hit (a hero: by that hero; a creep: by any creep, the API
-- has no per-creep read), did its own attack come after the step, and did it move 40+. One line per kind per 60s.
-- Chase samples are checked when our next attack is released: was the target still in attack range (inRangeNext).
local function KiteStats(unit)
	if unit._kiteStats == nil then
		local kinds = {}
		for _, kind in ipairs(KITE_KINDS) do
			kinds[kind] = {
				steps = 0,
				hitAfter = 0,
				late = 0,
				moved = 0,
				base = 0,
				baseHit = 0,
				inRange = 0,
				baseInRange = 0,
				fromHit = 0,
				baseFromHit = 0,
				-- #72 game 105: early steps (in the backswing right after the release), steps whose attack came over
				-- 0.25s past its due time (KiteRules.LateDue), attack orders given at the window's end
				early = 0,
				lateDue = 0,
				windowAttack = 0,
				why = {},
			}
		end
		unit._kiteStats = { since = DotaTime(), kinds = kinds }
	end
	return unit._kiteStats
end
local function ShortName(unit)
	local unitName = unit:GetUnitName() or "?"
	return (string.gsub(string.gsub(unitName, "^npc_dota_hero_", ""), "^npc_dota_", ""))
end
-- Start a sample unless one is still open (one per attack cycle). checkIn: seconds to the check (chase: our next
-- attack), else the attacker's next attack.
local function KiteSample(unit, attacker, kind, stepped, why, stepEnd, checkIn)
	if unit._kitePending ~= nil then
		return
	end
	local spa = unit:GetSecondsPerAttack()
	local kindStats = KiteStats(unit).kinds[kind]
	-- Not a like-for-like baseline (KiteRules.NOT_BASELINE): counted in no-step= once per attack cycle, no sample.
	if not stepped and KiteRules.NOT_BASELINE[why] then
		unit._kiteSkipNext = unit._kiteSkipNext or {}
		if GameTime() >= (unit._kiteSkipNext[kind] or -99) then
			unit._kiteSkipNext[kind] = GameTime() + spa
			kindStats.why[why] = (kindStats.why[why] or 0) + 1
		end
		return
	end
	local attackerSpa = attacker:GetSecondsPerAttack() or spa
	local window = checkIn or math.max(attackerSpa, spa) + 0.1
	if stepped then
		kindStats.steps = kindStats.steps + 1
	else
		kindStats.base = kindStats.base + 1
		kindStats.why[why] = (kindStats.why[why] or 0) + 1
	end
	unit._kitePending = {
		enemy = attacker,
		kind = kind,
		stepped = stepped,
		at = GameTime(),
		checkAt = GameTime() + window,
		window = window,
		stepEnd = stepEnd,
		stepLeft = stepEnd ~= nil and Fu.GetLocationToLocationDistance(unit:GetLocation(), stepEnd) or nil,
		closest = math.huge,
		-- fromHit: the unit we stepped from (not any creep) released an attack on us before the check.
		attackerLast = attacker:GetLastAttackTime(),
		fromHit = false,
	}
end
function X.KiteResultTick(unit)
	local pending = unit._kitePending
	-- moved: the bot came 40+ closer to the step's end point at some think before the check (the mode may walk it
	-- back by the check, so the position at the check says nothing).
	if pending ~= nil and pending.stepEnd ~= nil then
		pending.closest =
			math.min(pending.closest, Fu.GetLocationToLocationDistance(unit:GetLocation(), pending.stepEnd))
	end
	-- fromHit (#72, game 064: the creep metric counted any creep's hit): the attacker's last attack time moved after
	-- the sample started while its target was this bot. Read every frame, so the target at the release is seen.
	if pending ~= nil and pending.kind ~= "chase" and not pending.fromHit then
		local attacker = pending.enemy
		if
			Fu.IsValid(attacker)
			and attacker:GetLastAttackTime() > (pending.attackerLast or math.huge)
			and attacker:GetAttackTarget() == unit
		then
			pending.fromHit = true
		end
	end
	-- A chase step: attack at once when the target is back in range before the step ends (X.ChaseReattack).
	if pending ~= nil and pending.kind == "chase" and pending.stepped and GameTime() < pending.checkAt then
		X.ChaseReattack(unit, pending)
	end
	if pending ~= nil and GameTime() >= pending.checkAt then
		unit._kitePending = nil
		local kindStats = KiteStats(unit).kinds[pending.kind]
		local hit, inRange = false, false
		if pending.kind == "chase" then
			local target = pending.enemy
			inRange = Fu.IsValidHero(target)
				and target:IsAlive()
				and KiteRules.InAttackRange(
					GetUnitToUnitDistance(unit, target),
					unit:GetAttackRange(),
					unit:GetBoundingRadius(),
					target:GetBoundingRadius()
				)
		elseif pending.kind == "hero" then
			hit = Fu.IsValidHero(pending.enemy) and unit:WasRecentlyDamagedByHero(pending.enemy, pending.window)
		else
			hit = unit:WasRecentlyDamagedByCreep(pending.window)
		end
		if pending.stepped then
			if hit then
				kindStats.hitAfter = kindStats.hitAfter + 1
			end
			if pending.fromHit then
				kindStats.fromHit = kindStats.fromHit + 1
			end
			if inRange then
				kindStats.inRange = kindStats.inRange + 1
			end
			local attacked = unit:GetLastAttackTime() >= pending.at
			if not attacked then
				kindStats.late = kindStats.late + 1
			end
			if pending.early then
				kindStats.early = kindStats.early + 1
			end
			if pending.dueAt ~= nil and KiteRules.LateDue(pending.at, pending.dueAt, unit:GetLastAttackTime()) then
				kindStats.lateDue = kindStats.lateDue + 1
			end
			if pending.kind == "chase" then
				-- One line per chase step (about 20-40 a game): did our attack follow it (the same test as late-attack),
				-- was the target in range at the check, and which order attacked (queue: the attack queued behind the
				-- step; frame: X.ChaseReattack once the target was back in range).
				-- Game 106 decision (Huskar's chase step): attack= kept / late / lost (KiteRules.ChaseAttackOutcome),
				-- late= seconds past the due time (- when none came), the target's distance at the step and at the
				-- check (-1: not seen), and the extrapolation horizon.
				local target = pending.enemy
				local lastAttack = unit:GetLastAttackTime()
				local distAfter = -1
				if Fu.IsValid(target) and target:CanBeSeen() then
					distAfter = GetUnitToUnitDistance(unit, target)
				end
				pcall(
					print,
					string.format(
						"[SHy-KITE] t=%.0f %s chase-result result=%s attack=%s late=%s inRange=%d reattack=%s target=%s step=%d distStep=%d distAfter=%d horizon=%.2f",
						DotaTime(),
						ShortName(unit),
						attacked and "attacked" or "no-attack",
						pending.dueAt and KiteRules.ChaseAttackOutcome(pending.at, pending.dueAt, lastAttack) or "-",
						(attacked and pending.dueAt) and string.format("%.2f", lastAttack - pending.dueAt) or "-",
						inRange and 1 or 0,
						pending.reattack or "queue",
						Fu.IsValid(target) and ShortName(target) or "-",
						pending.step or 0,
						pending.distStep or -1,
						distAfter,
						pending.horizon or 0
					)
				)
			end
			if pending.stepLeft ~= nil and pending.stepLeft - pending.closest >= 40 then
				kindStats.moved = kindStats.moved + 1
			end
		else
			if hit then
				kindStats.baseHit = kindStats.baseHit + 1
			end
			if pending.fromHit then
				kindStats.baseFromHit = kindStats.baseFromHit + 1
			end
			if inRange then
				kindStats.baseInRange = kindStats.baseInRange + 1
			end
		end
	end
	local stats = unit._kiteStats
	if stats ~= nil and DotaTime() - stats.since >= 60 then
		for _, kind in ipairs(KITE_KINDS) do
			local kindStats = stats.kinds[kind]
			if kindStats.steps > 0 or kindStats.base > 0 or next(kindStats.why) ~= nil then
				local why = {}
				for reason, count in pairs(kindStats.why) do
					why[#why + 1] = reason .. ":" .. count
				end
				table.sort(why)
				if kind == "chase" then
					pcall(
						print,
						string.format(
							"[SHy-KITE] t=%.0f %s result kind=chase steps=%d inRangeNext=%d late-attack=%d late-due=%d moved=%d base=%d base-inRangeNext=%d no-step=%s window=%.0fs",
							DotaTime(),
							ShortName(unit),
							kindStats.steps,
							kindStats.inRange,
							kindStats.late,
							kindStats.lateDue,
							kindStats.moved,
							kindStats.base,
							kindStats.baseInRange,
							#why > 0 and table.concat(why, ",") or "-",
							DotaTime() - stats.since
						)
					)
				else
					pcall(
						print,
						string.format(
							"[SHy-KITE] t=%.0f %s result kind=%s steps=%d hit-after=%d fromHit=%d late-attack=%d late-due=%d early=%d window-attack=%d moved=%d base=%d base-hit=%d baseFromHit=%d no-step=%s window=%.0fs",
							DotaTime(),
							ShortName(unit),
							kind,
							kindStats.steps,
							kindStats.hitAfter,
							kindStats.fromHit,
							kindStats.late,
							kindStats.lateDue,
							kindStats.early,
							kindStats.windowAttack,
							kindStats.moved,
							kindStats.base,
							kindStats.baseHit,
							kindStats.baseFromHit,
							#why > 0 and table.concat(why, ",") or "-",
							DotaTime() - stats.since
						)
					)
				end
			end
		end
		unit._kiteStats = nil
	end
end
-- Laning: a last hit (or deny) that would be due before the step and our next attack are over. The laning mode
-- times its last hits the same way (mode_laning_generic.lua GetBestLastHitCreep: attack damage - 3,
-- Fu.GetAttackProDelayTime, the creep attacks already on their way).
function X.KiteLastHitDue(unit, step)
	local stepSeconds = KiteRules.StepSeconds(step, unit:GetCurrentMovementSpeed())
	local hit = unit:GetAttackDamage() - 3
	local radius = math.min(1600, unit:GetAttackRange() + 200)
	for _, enemyCreeps in ipairs({ true, false }) do
		for _, creep in pairs(unit:GetNearbyLaneCreeps(radius, enemyCreeps) or {}) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
				local horizon = stepSeconds + Fu.GetAttackProDelayTime(unit, creep)
				local ourHit = creep:GetActualIncomingDamage(hit, DAMAGE_TYPE_PHYSICAL)
				local others = Fu.GetTotalAttackWillRealDamage(creep, horizon)
				if KiteRules.LastHitDue(creep:GetHealth(), ourHit, others) then
					return true
				end
			end
		end
	end
	return false
end
-- Team roam's last-hit overlay (#171, bots/lib/systems/last_hit_overlay.lua, not on main yet) owns a hit while
-- unit._lhOwn is set: from its attack order until the attack is released, the unit dies or 1s passes. It runs after
-- this hook in ItemUsageThink, so a kite or chase step would replace its swing: none meanwhile. A plain field read,
-- so this works with or without #171. [SHy-KITE] kite-skip why=overlay-owns once per hold (and at most every 3s).
-- A passing hit while walking (#392, bots/lib/systems/walk_hit.lua, unit._walkHit) holds the same way until its
-- attack point.
local function OverlayOwns(unit, kind)
	local own = unit._lhOwn or unit._walkHit
	if own == nil then
		return false
	end
	if unit._kiteOverlaySeen ~= own and DotaTime() >= (unit._kiteOverlayLogAt or -99) + 3 then
		unit._kiteOverlaySeen = own
		unit._kiteOverlayLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-KITE] t=%.0f %s kite-skip why=overlay-owns kind=%s mode=%d",
				DotaTime(),
				ShortName(unit),
				kind,
				unit:GetActiveMode()
			)
		)
	end
	return true
end
-- The step away is off (KiteRules.AWAY_STEP_ON, maintainer 2026-12-24): every caller (the per-think hook's X.TryKite
-- and X.KiteStep, the override attack mode's X.TryKite) ends here with no step, so the mode's attack order stands.
-- [SHy-KITE] t= <hero> kite-off kind= attacker= mode= cycles= at most every 20s per bot (cycles: attack cycles with a
-- melee unit on the bot since the last line), so a game shows the situation came up and no step was given.
local function AwayStepOff(unit, attacker, kind)
	local lastAttack = unit:GetLastAttackTime()
	if unit._kiteOffCycle ~= lastAttack then
		unit._kiteOffCycle = lastAttack
		unit._kiteOffCycles = (unit._kiteOffCycles or 0) + 1
	end
	if DotaTime() >= (unit._kiteOffLogAt or -99) + 20 then
		unit._kiteOffLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-KITE] t=%.0f %s kite-off kind=%s attacker=%s mode=%d cycles=%d",
				DotaTime(),
				ShortName(unit),
				kind,
				ShortName(attacker),
				unit:GetActiveMode(),
				unit._kiteOffCycles
			)
		)
		unit._kiteOffCycles = 0
	end
end
-- One kite step from attacker while target stays in range. Returns true when it issued the step.
function X.KiteStep(unit, attacker, target, kind)
	if not KiteRules.AWAY_STEP_ON then
		AwayStepOff(unit, attacker, kind)
		return false
	end
	if OverlayOwns(unit, kind) then
		return false
	end
	if Fu.IsDisabled(attacker) or attacker:IsRooted() or unit:IsRooted() then
		return false
	end
	local spa = unit:GetSecondsPerAttack()
	local from, to, point = KiteRules.Window(spa, unit:GetAttackPoint(), unit:GetAttackSpeed())
	local tooFast, gap = KiteRules.TooFast(from, to, unit:GetCurrentMovementSpeed())
	if tooFast then
		KiteSample(unit, attacker, kind, false, "fast")
		if DotaTime() >= (unit._kiteSkipLogAt or -99) + 20 then
			unit._kiteSkipLogAt = DotaTime()
			pcall(
				print,
				string.format(
					"[SHy-KITE] t=%.0f %s kite-skip why=fast-attack kind=%s gap=%.2f spa=%.2f",
					DotaTime(),
					ShortName(unit),
					kind,
					gap,
					spa
				)
			)
		end
		return false
	end
	local lastAttack = unit:GetLastAttackTime()
	local since = GameTime() - lastAttack
	if not KiteRules.InWindow(since, from, to) then
		return false
	end
	-- Never cut a wind-up that is playing now (attack activity 1503, as in combat.lua).
	if unit:GetAnimActivity() == 1503 and unit:GetAnimCycle() < unit:GetAttackPoint() + 0.05 then
		return false
	end
	-- One step per attack cycle (#72 game 105): the attack mode asks on every think, and each ask gave a new step from
	-- where the bot stood, so with the window starting at the release the bot walked most of the cycle. The step of
	-- this cycle is kept (the same end point) until the bot is there; then the mode's attack order goes.
	-- Not past the step's own window end (the window less the turn back, game 106 fix): there the attack order goes
	-- (X.KiteWindowAttack), and a move order now would cancel it.
	local cycleStep = unit._kiteCycleStep
	if cycleStep ~= nil and cycleStep.lastAttack == lastAttack then
		if GameTime() <= cycleStep.endAt and GetUnitToLocationDistance(unit, cycleStep.stepEnd) > 30 then
			unit:Action_MoveToLocation(cycleStep.stepEnd)
			return true
		end
		return false
	end
	local here, attackerAt, targetAt = unit:GetLocation(), attacker:GetLocation(), target:GetLocation()
	local range = unit:GetAttackRange()
	local step, endX, endY = KiteRules.Step(here.x, here.y, attackerAt.x, attackerAt.y, targetAt.x, targetAt.y, range)
	if step == nil then
		KiteSample(unit, attacker, kind, false, "no-room")
		return false
	end
	local early = since < point + KiteRules.BUF
	-- The turn back to the target at the step's end (every step, game 106 fix; before, only the early step read it).
	-- Cutting the step keeps its heading, so the turn stays the same.
	local turn = KiteRules.StepTurnSeconds(here.x, here.y, endX, endY, targetAt.x, targetAt.y, unit:GetUnitName())
	-- The step's window ends the turn back + FIT_MARGIN earlier (#72 game 106 / 108 / 111 fix: late-attack 12 of 88
	-- then 12 of 41 then 10 of 38; turn alone was not enough on early steps): no step after that, it counts as
	-- no-step=turn (not a baseline sample).
	local windowEnd = KiteRules.StepWindowEnd(to, turn)
	if since > windowEnd then
		KiteSample(unit, attacker, kind, false, "turn")
		return false
	end
	-- Every step is cut to what fits before the next wind-up. The early step (in the backswing right after the release)
	-- fits its walk EARLY_WALK_DIV times, the turn and FIT_MARGIN (KiteRules.FitEarlyStep, game 105 / 108 / 111); else
	-- no step yet. A later step fits its walk in the step's window (KiteRules.FitStep, #72 game 107 fix: late-due 21 of
	-- 60 steps, Viper 9 of 11, his 250 steps at since=0.36-0.38 had 0.1-0.15 s left); under MIN_STEP it is no-step=fit
	-- (not a baseline sample).
	local fullStep = step
	local fitted
	if early then
		fitted = KiteRules.FitEarlyStep(step, unit:GetCurrentMovementSpeed(), to - since, turn)
		if fitted == nil then
			return false
		end
	else
		fitted = KiteRules.FitStep(step, unit:GetCurrentMovementSpeed(), windowEnd - since)
		if fitted == nil then
			KiteSample(unit, attacker, kind, false, "fit")
			return false
		end
	end
	if fitted < step then
		local cutX = here.x + (endX - here.x) * fitted / step
		local cutY = here.y + (endY - here.y) * fitted / step
		-- the shorter step must still end in range of the target (the full one does)
		local dx, dy = targetAt.x - cutX, targetAt.y - cutY
		if math.sqrt(dx * dx + dy * dy) > range - KiteRules.RANGE_MARGIN then
			if not early then
				KiteSample(unit, attacker, kind, false, "fit")
			end
			return false
		end
		endX, endY, step = cutX, cutY, fitted
	end
	-- No step that leaves the target out of attack range once the walk and the turn are over (game 106 fix): the next
	-- attack would need a walk back. Where he will be: his extrapolated location (only while we see him).
	if target:CanBeSeen() then
		local future =
			target:GetExtrapolatedLocation(KiteRules.StepSeconds(step, unit:GetCurrentMovementSpeed()) + turn)
		-- GetExtrapolatedLocation on a lane creep or a neutral is unverified in game (used on heroes so far): no
		-- answer, no check.
		if
			future ~= nil
			and KiteRules.TargetLeavesRange(
				endX,
				endY,
				future.x,
				future.y,
				range,
				unit:GetBoundingRadius(),
				target:GetBoundingRadius()
			)
		then
			KiteSample(unit, attacker, kind, false, "target-leaves")
			return false
		end
	end
	if X.KiteLastHitDue(unit, step) then
		KiteSample(unit, attacker, kind, false, "last-hit")
		return false
	end
	local away = Vector(endX, endY, here.z)
	if not IsLocationPassable(away) then
		KiteSample(unit, attacker, kind, false, "blocked")
		return false
	end
	unit:Action_MoveToLocation(away)
	KiteSample(unit, attacker, kind, true, nil, away)
	local pending = unit._kitePending
	if pending ~= nil and pending.stepped and pending.at == GameTime() then
		pending.early = early
		pending.dueAt = lastAttack + spa
	end
	unit._kiteCycleStep = { lastAttack = lastAttack, stepEnd = away, endAt = lastAttack + windowEnd }
	-- The attack order again at the window's end, if none of ours was released by then (X.KiteWindowAttack).
	unit._kiteWindowAttack = {
		target = target,
		kind = kind,
		mode = unit:GetActiveMode(),
		at = lastAttack + windowEnd,
		stepAt = GameTime(),
	}
	-- From lines: every 2s for heroes (about 30 a game), every 10s for creeps (many more steps; the result line
	-- has the counts).
	unit._kiteLogAt = unit._kiteLogAt or {}
	if DotaTime() >= (unit._kiteLogAt[kind] or -99) + (kind == "hero" and 2 or 10) then
		unit._kiteLogAt[kind] = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-KITE] t=%.0f %s from %s kind=%s mode=%d target=%s dist=%d step=%d since=%.2f window=%.2f-%.2f spa=%.2f early=%s turn=%.2f full=%d left=%.2f",
				DotaTime(),
				ShortName(unit),
				ShortName(attacker),
				kind,
				unit:GetActiveMode(),
				ShortName(target),
				GetUnitToUnitDistance(unit, attacker),
				step,
				since,
				from,
				to,
				spa,
				-- yes: a step inside the wind-up after the release, which the window before game 104's fix
				-- (from = point + BUF) did not allow.
				early and "yes" or "no",
				turn,
				-- full: KiteRules.Step's length before the cut; left: the step's window end less since (game 107 fix:
				-- step / movement speed fits in it)
				fullStep,
				windowEnd - since
			)
		)
	end
	return true
end
-- Attack mode against a melee hero (the override attack mode calls this from its Think, the hook below for Valve's
-- attack mode): the hero has to be a threat, on us, chasing us or close.
function X.TryKite(unit, meleeEnemy)
	if
		unit:GetAttackRange() <= KiteRules.MELEE_RANGE
		or not Fu.IsValidHero(meleeEnemy)
		or meleeEnemy:GetAttackRange() > KiteRules.MELEE_RANGE
		or Fu.IsSuspiciousIllusion(meleeEnemy)
	then
		return false
	end
	if not X.MeleeThreat(unit, meleeEnemy) then
		return false
	end
	return X.KiteStep(unit, meleeEnemy, meleeEnemy, "hero")
end
-- A melee hero on us, chasing us, or close.
function X.MeleeThreat(unit, meleeEnemy)
	return meleeEnemy:GetAttackRange() <= KiteRules.MELEE_RANGE
		and not Fu.IsSuspiciousIllusion(meleeEnemy)
		and (
			meleeEnemy:GetAttackTarget() == unit
			or Fu.IsChasingTarget(meleeEnemy, unit)
			or GetUnitToUnitDistance(unit, meleeEnemy) < meleeEnemy:GetAttackRange() + 150
		)
end
-- The nearest melee unit hitting unit: an enemy hero first, then a lane creep, then a neutral. The scans only run
-- when unit was damaged by that kind in the last 1.5s.
function X.FindMeleeAttacker(unit)
	local best, bestKind, bestDist = nil, nil, math.huge
	local function consider(candidate, kind)
		if
			Fu.IsValid(candidate)
			and candidate:GetAttackTarget() == unit
			and candidate:GetAttackRange() <= KiteRules.MELEE_RANGE
		then
			local dist = GetUnitToUnitDistance(unit, candidate)
			if dist < bestDist then
				best, bestKind, bestDist = candidate, kind, dist
			end
		end
	end
	if unit:WasRecentlyDamagedByAnyHero(1.5) then
		for _, enemy in pairs(unit:GetNearbyHeroes(600, true, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
				consider(enemy, "hero")
			end
		end
		if best ~= nil then
			return best, bestKind
		end
	end
	if unit:WasRecentlyDamagedByCreep(1.5) then
		for _, creep in pairs(unit:GetNearbyLaneCreeps(500, true) or {}) do
			consider(creep, "lane")
		end
		if best == nil then
			for _, creep in pairs(unit:GetNearbyNeutralCreeps(500) or {}) do
				consider(creep, "jungle")
			end
		end
	end
	return best, bestKind
end
-- Modes that move the bot on purpose (retreat, Valve's dodging) or that a step would spoil (Roshan pit).
local NO_KITE_MODES = {
	[BOT_MODE_RETREAT] = true,
	[BOT_MODE_EVASIVE_MANEUVERS] = true,
	[BOT_MODE_ROSHAN] = true,
}
-- A mode or hero script holding the bot (outpost hold, a cast hold, Clinkz's invisible hunt, Techies' plant).
local function KiteHeld(unit)
	local now = DotaTime()
	return now < (unit._outpostHoldUntil or -1)
		or now < (unit._castHoldUntil or -1)
		or now < (unit._clinkzHuntUntil or -1)
		or now < (unit._madHoldUntil or -1)
end
-- After a chase step (#72, game 065: in 9 of 23 steps no attack of ours came before the check, and the target was in
-- range at the next check in only 5): the target is back in attack range while the step still runs, so attack now
-- instead of walking on to the step's end. Once per step, and only while nothing else holds the bot: the same
-- target, alive and attackable, no team roam overlay hit (_lhOwn), no hold, no mode without kiting, not invisible,
-- not already attacking it.
function X.ChaseReattack(unit, pending)
	local target = pending.enemy
	if pending.reattack ~= nil or not Fu.IsValidHero(target) or not target:IsAlive() then
		return false
	end
	if unit:GetAttackTarget() == target or unit._lhOwn ~= nil or unit._walkHit ~= nil or KiteHeld(unit) then
		return false
	end
	if NO_KITE_MODES[unit:GetActiveMode()] or unit:IsInvisible() or Fu.CanNotUseAction(unit) then
		return false
	end
	-- The mode moved on to another target: not ours to attack.
	local modeTarget = unit:GetTarget()
	if not Fu.CanBeAttacked(target) or Fu.IsValid(modeTarget) and modeTarget ~= target then
		return false
	end
	-- Back in range by the chase step's own test (KiteRules.ChaseStep "in-range": range less RANGE_MARGIN, centre to
	-- centre), so X.ChaseStep gives no new step after this attack in the same frame.
	if GetUnitToUnitDistance(unit, target) > unit:GetAttackRange() - KiteRules.RANGE_MARGIN then
		return false
	end
	pending.reattack = "frame"
	unit:Action_AttackUnit(target, false)
	return true
end
-- The attack order at the end of a kite step's window (#72 game 105: late-attack rose from 2 of 33 steps to 14 of 74
-- once the window started at the release). Every frame (X.TryKiteInAttack): once the window of the cycle with a step
-- ends (unit._kiteWindowAttack.at) and no attack of ours was released since the step, attack the same target again,
-- with X.ChaseReattack's guards: alive and attackable, not attacking it already, no team roam overlay hit, no hold,
-- the same mode as at the step and not one without kiting, not invisible, and for a hero the mode's target unchanged.
-- [SHy-KITE] t= <hero> window-attack kind= target= late= dist= (late: seconds past the window's end), at most every
-- 3s per bot; the count is window-attack= on the result line.
function X.KiteWindowAttack(unit)
	local plan = unit._kiteWindowAttack
	if plan == nil or GameTime() < plan.at then
		return false
	end
	local now = GameTime()
	-- Drop only when stale or an attack of ours already went out since the step (#72 game 111: clearing the plan
	-- before the guards meant a one-think hold / mode flicker / last-hit overlay lost the re-attack and the step
	-- counted late-attack). A failed guard leaves the plan for a later think while WindowAttackDue still holds.
	if not KiteRules.WindowAttackDue(now, plan, unit:GetLastAttackTime()) then
		unit._kiteWindowAttack = nil
		return false
	end
	local target = plan.target
	if not Fu.IsValid(target) or not target:IsAlive() or not Fu.CanBeAttacked(target) then
		return false
	end
	if unit:GetAttackTarget() == target or unit._lhOwn ~= nil or KiteHeld(unit) then
		return false
	end
	local mode = unit:GetActiveMode()
	if mode ~= plan.mode or NO_KITE_MODES[mode] or unit:IsInvisible() or Fu.CanNotUseAction(unit) then
		return false
	end
	if Fu.IsValidHero(target) then
		local modeTarget = unit:GetTarget()
		if Fu.IsValid(modeTarget) and modeTarget ~= target then
			return false
		end
	end
	unit._kiteWindowAttack = nil
	unit:Action_AttackUnit(target, false)
	local stats = KiteStats(unit).kinds[plan.kind]
	if stats ~= nil then
		stats.windowAttack = stats.windowAttack + 1
	end
	if DotaTime() >= (unit._kiteWindowAttackLogAt or -99) + 3 then
		unit._kiteWindowAttackLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-KITE] t=%.0f %s window-attack kind=%s target=%s late=%.2f dist=%d",
				DotaTime(),
				ShortName(unit),
				plan.kind,
				ShortName(target),
				now - plan.at,
				GetUnitToUnitDistance(unit, target)
			)
		)
	end
	return true
end
-- Enemy heroes near the chase target or near us (the most of the two) and our heroes near us, kept for 0.3s per bot
-- (the chase gate asks on every frame with a step to give; #52 perf).
local function ChaseGroupCounts(unit, here, targetAt)
	local cache = unit._kiteGroup
	local now = GameTime()
	if cache ~= nil and now < cache.untilTime then
		return cache.enemies, cache.allies
	end
	local enemies = math.max(
		#Fu.GetEnemiesNearLoc(targetAt, KiteRules.CHASE_GROUP_RADIUS),
		#Fu.GetEnemiesNearLoc(here, KiteRules.CHASE_GROUP_RADIUS)
	)
	local allies = #Fu.GetAlliesNearLoc(here, KiteRules.CHASE_ALLY_RADIUS)
	unit._kiteGroup = { untilTime = now + 0.3, enemies = enemies, allies = allies }
	return enemies, allies
end
-- Chase step toward an enemy hero target that runs out of range (kind=chase). The caller made sure no melee unit
-- is hitting the bot (stepping away wins). Returns true when it issued the step.
function X.ChaseStep(unit, target)
	if OverlayOwns(unit, "chase") then
		return false
	end
	-- This step's attack is already given (X.ChaseReattack): no new move over it.
	local pending = unit._kitePending
	if pending ~= nil and pending.kind == "chase" and pending.reattack ~= nil then
		return false
	end
	if target:GetTeam() == unit:GetTeam() or Fu.IsSuspiciousIllusion(target) or unit:IsRooted() then
		return false
	end
	-- One chase step per attack cycle (#72, game 106 decision: Huskar's chase step). Before, every think of the window
	-- gave a new move from where the bot stood and returned true, and a true from the hook ends ItemUsageThink
	-- (ability_item_usage_generic.lua) before the hero's spells and items: for Huskar, Life Break, Inner Fire and the
	-- Armlet would wait for the whole window. The step's move and the attack queued behind it stay; the rest of the
	-- cycle belongs to the mode and the spells.
	local lastAttack = unit:GetLastAttackTime()
	if unit._kiteChaseCycle == lastAttack then
		return false
	end
	local spa = unit:GetSecondsPerAttack()
	local range = unit:GetAttackRange()
	local from, to, point = KiteRules.Window(spa, unit:GetAttackPoint(), unit:GetAttackSpeed())
	local since = GameTime() - lastAttack
	local nextIn = KiteRules.NextAttackIn(spa, since, point)
	local here, targetAt = unit:GetLocation(), target:GetLocation()
	-- Extrapolated to our next attack, at most KiteRules.CHASE_HORIZON ahead.
	local horizon = KiteRules.ChaseHorizon(nextIn)
	local ahead = target:GetExtrapolatedLocation(horizon)
	local step, endX, endY = KiteRules.ChaseStep(here.x, here.y, targetAt.x, targetAt.y, ahead.x, ahead.y, range)
	if step == nil then
		return false
	end
	local checkIn = nextIn + 0.1
	-- Not toward a group: 2+ enemy heroes near the target or near us, and fewer of us (KiteRules.ChaseOutnumbered).
	-- First of the gates (game 065: after the fast / window checks it never came up, 0 lines in 168 fast skips). It
	-- runs on every frame with a chase step to give, so the counts are kept for 0.3s.
	local enemies, allies = ChaseGroupCounts(unit, here, targetAt)
	if KiteRules.ChaseOutnumbered(enemies, allies) then
		KiteSample(unit, target, "chase", false, "outnumbered", nil, checkIn)
		unit._kiteLogAt = unit._kiteLogAt or {}
		if DotaTime() >= (unit._kiteLogAt.outnumbered or -99) + 10 then
			unit._kiteLogAt.outnumbered = DotaTime()
			pcall(
				print,
				string.format(
					"[SHy-KITE] t=%.0f %s chase-skip why=outnumbered target=%s enemies=%d allies=%d dist=%d",
					DotaTime(),
					ShortName(unit),
					ShortName(target),
					enemies,
					allies,
					GetUnitToUnitDistance(unit, target)
				)
			)
		end
		return false
	end
	if KiteRules.TooFast(from, to, unit:GetCurrentMovementSpeed()) then
		KiteSample(unit, target, "chase", false, "fast", nil, checkIn)
		return false
	end
	if not KiteRules.InWindow(since, from, to) then
		return false
	end
	if unit:GetAnimActivity() == 1503 and unit:GetAnimCycle() < unit:GetAttackPoint() + 0.05 then
		return false
	end
	-- The step ends before our next wind-up can start (game 065: 9 of 23 steps had no attack before the check), less the
	-- turn to face him at its end (#72 game 107 fix: every step fits the step's window, KiteRules.StepWindowEnd; a step
	-- toward where he will be needs little or no turn).
	local turn = KiteRules.StepTurnSeconds(here.x, here.y, endX, endY, ahead.x, ahead.y, unit:GetUnitName())
	local fitted =
		KiteRules.FitChaseStep(step, unit:GetCurrentMovementSpeed(), KiteRules.StepWindowEnd(to, turn) - since)
	if fitted == nil then
		KiteSample(unit, target, "chase", false, "no-time", nil, checkIn)
		return false
	end
	if fitted < step then
		endX = here.x + (endX - here.x) * fitted / step
		endY = here.y + (endY - here.y) * fitted / step
		step = fitted
	end
	local stepEnd = Vector(endX, endY, here.z)
	-- Not into an enemy tower's range (+100): #159's chase-stop rule is not on this branch.
	for _, tower in pairs(unit:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) and GetUnitToLocationDistance(tower, stepEnd) <= tower:GetAttackRange() + 100 then
			KiteSample(unit, target, "chase", false, "tower", nil, checkIn)
			return false
		end
	end
	if X.KiteLastHitDue(unit, step) then
		KiteSample(unit, target, "chase", false, "last-hit", nil, checkIn)
		return false
	end
	if not IsLocationPassable(stepEnd) then
		KiteSample(unit, target, "chase", false, "blocked", nil, checkIn)
		return false
	end
	-- Every step gets its chase-result line (game 106 decision): an open sample without a step (a lane or jungle
	-- baseline, or this kind's gate a think ago) would make KiteSample drop this one, so it ends here unchecked. A
	-- step's own open sample (its result still owed) waits a think instead.
	local open = unit._kitePending
	if open ~= nil then
		if open.stepped then
			return false
		end
		unit._kitePending = nil
	end
	-- The attack follows the step (game 065: a bare move left the next attack to the mode's next order); the
	-- per-frame check in X.KiteResultTick attacks at once when the target is back in range before the step ends.
	unit:Action_MoveToLocation(stepEnd)
	unit:ActionQueue_AttackUnit(target, false)
	unit._kiteChaseCycle = lastAttack
	local distStep = GetUnitToUnitDistance(unit, target)
	KiteSample(unit, target, "chase", true, nil, stepEnd, checkIn)
	pending = unit._kitePending
	if pending ~= nil and pending.kind == "chase" and pending.step == nil then
		pending.step = step
		pending.distStep = distStep
		pending.horizon = horizon
		-- our next attack is due spa after the release before the step (KiteRules.ChaseAttackOutcome)
		pending.dueAt = lastAttack + spa
	end
	unit._kiteLogAt = unit._kiteLogAt or {}
	if DotaTime() >= (unit._kiteLogAt.chase or -99) + 2 then
		unit._kiteLogAt.chase = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-KITE] t=%.0f %s chase %s kind=chase mode=%d dist=%d ahead=%d horizon=%.2f enemies=%d allies=%d step=%d since=%.2f window=%.2f-%.2f spa=%.2f range=%d turn=%.2f",
				DotaTime(),
				ShortName(unit),
				ShortName(target),
				unit:GetActiveMode(),
				distStep,
				GetUnitToLocationDistance(unit, ahead),
				horizon,
				enemies,
				allies,
				step,
				since,
				from,
				to,
				spa,
				range,
				turn
			)
		)
	end
	return true
end
-- For the override attack mode's Think (after X.TryKite): chase the hero it attacks, unless a melee unit is on the
-- bot (stepping away wins) or a hold, invisibility or the mode rules it out.
function X.TryChase(unit, target)
	if
		not Fu.IsValidHero(target)
		or unit:GetAttackRange() <= KiteRules.MELEE_RANGE
		or NO_KITE_MODES[unit:GetActiveMode()]
		or KiteHeld(unit)
		or unit:IsInvisible()
		or X.MeleeThreat(unit, target)
		or X.FindMeleeAttacker(unit) ~= nil
		or not KiteRules.ChaseStepOn(unit:GetUnitName())
	then
		return false
	end
	return X.ChaseStep(unit, target)
end
local function KiteHook(unit)
	local mode = unit:GetActiveMode()
	if NO_KITE_MODES[mode] or unit:GetAttackRange() <= KiteRules.MELEE_RANGE then
		return false
	end
	local target = unit:GetAttackTarget()
	if mode == BOT_MODE_ATTACK and unit._ohaAttackOverride then
		return false
	end
	if not Fu.IsValid(target) and mode ~= BOT_MODE_ATTACK then
		return false
	end
	if KiteHeld(unit) or Fu.CanNotUseAction(unit) or unit:IsInvisible() then
		return false
	end
	local heroTarget = Fu.IsValidHero(target) and target or nil
	if mode == BOT_MODE_ATTACK then
		heroTarget = heroTarget or unit:GetTarget()
		if Fu.IsValidHero(heroTarget) and X.MeleeThreat(unit, heroTarget) then
			return X.TryKite(unit, heroTarget)
		end
	end
	local attacker, kind = X.FindMeleeAttacker(unit)
	if attacker ~= nil then
		if not Fu.IsValid(target) then
			return false
		end
		return X.KiteStep(unit, attacker, target, kind)
	end
	-- No melee unit on us: chase a hero target that runs out of range (heroes on KiteRules.CHASE_STEP_HEROES).
	if Fu.IsValidHero(heroTarget) and KiteRules.ChaseStepOn(unit:GetUnitName()) then
		return X.ChaseStep(unit, heroTarget)
	end
	return false
end
-- Per-think hook (ability_item_usage_generic.lua) for every mode. Heroes on the override attack mode
-- (unit._ohaAttackOverride, set by mode_attack_generic.lua) kite from its Think while attack mode runs. Returns
-- true when it issued the step. The call site's pcall would hide an error (and with it all kiting): the first 3
-- distinct ones per bot print as [SHy-ERROR].
function X.TryKiteInAttack(unit)
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(unit) then
		return false
	end
	if unit == nil or not unit:IsAlive() then
		return false
	end
	pcall(X.KiteResultTick, unit)
	-- the attack order at a kite step's window end: this think's order, no step on top of it
	local okWindow, attacked = pcall(X.KiteWindowAttack, unit)
	if okWindow and attacked then
		return true
	end
	local ok, kited = pcall(KiteHook, unit)
	if ok then
		return kited == true
	end
	unit._kiteErrs = unit._kiteErrs or {}
	local key = tostring(kited)
	if not unit._kiteErrs[key] and (unit._kiteErrCount or 0) < 3 then
		unit._kiteErrs[key] = true
		unit._kiteErrCount = (unit._kiteErrCount or 0) + 1
		pcall(print, string.format("[SHy-ERROR] t=%.0f %s kite: %s", DotaTime(), ShortName(unit), key))
	end
	return false
end
return X
