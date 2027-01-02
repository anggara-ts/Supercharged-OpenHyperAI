-- Wisp: skill build, item build, and ability use for this hero.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local BotActionDesire = Dota.BotActionDesire
local BotMode = Dota.BotMode
local UnitType = Dota.UnitType
local Buff = require(GetScriptDirectory() .. "/lib/data/buff")
local healingModifiers = Buff.hero_is_healing
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local GetTeamFountainTpPoint = Utils.GetTeamFountainTpPoint
local HasAnyEffect = Utils.HasAnyEffect
local IsValidHero = Utils.IsValidHero
local RelocateRules = require(GetScriptDirectory() .. "/lib/systems/relocate_rules")
local TetherRules = require(GetScriptDirectory() .. "/lib/systems/tether_rules")
local WispManaRules = require(GetScriptDirectory() .. "/lib/systems/wisp_mana_rules")
local TeamMemory = require(GetScriptDirectory() .. "/lib/systems/team_memory")
local HeroBuilder = require(GetScriptDirectory() .. "/lib/hero/hero_builder")
local buildHeroConfig = HeroBuilder.buildHeroConfig
local buildHeroExport = HeroBuilder.buildHeroExport
local relocateHpThreshold = 0.2
local retreatHpThreshold = 0.25
local spiritsMinCreeps = 2
local spiritsManaThreshold = 0.4
local bot = GetBot()
local Minion = dofile(GetScriptDirectory() .. "/lib/hero/minion")
local heroConfig = buildHeroConfig(bot, {
	skills = { default = { 2, 1, 2, 3, 2, 6, 2, 3, 3, 3, 6, 1, 1, 1, 6 } },
	talents = { default = { t25 = { 10, 0 }, t20 = { 10, 0 }, t15 = { 0, 10 }, t10 = { 0, 10 } } },
	items = {
		-- Stratz 7.42a, week of 10 Dec 2026: pos 1 has 866 matches, built from pos 2 (4,691) (tools/item-builds/generate.js).
		pos_1 = {
			"item_tango",
			"item_double_branches",
			"item_faerie_fire",
			"item_magic_wand",
			"item_null_talisman",
			"item_ultimate_scepter",
			"item_boots",
			"item_black_king_bar",
			"item_shivas_guard",
			"item_sheepstick",
			"item_travel_boots",
			"item_ultimate_scepter_2",
			"item_wind_waker",
			"item_helm_of_the_dominator",
			"item_aghanims_shard",
			"item_moon_shard",
			"item_travel_boots_2",
		},
		-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 4,691 matches (tools/item-builds/generate.js).
		pos_2 = {
			"item_tango",
			"item_double_branches",
			"item_faerie_fire",
			"item_magic_wand",
			"item_null_talisman",
			"item_ultimate_scepter",
			"item_black_king_bar",
			"item_shivas_guard",
			"item_sheepstick",
			"item_ultimate_scepter_2",
			"item_wind_waker",
			"item_lotus_orb",
		},
		-- Stratz 7.42a, week of 10 Dec 2026: pos 3 has 666 matches, built from pos 2 (4,691) (tools/item-builds/generate.js).
		pos_3 = {
			"item_tango",
			"item_double_branches",
			"item_faerie_fire",
			"item_magic_wand",
			"item_null_talisman",
			"item_ultimate_scepter",
			"item_black_king_bar",
			"item_shivas_guard",
			"item_sheepstick",
			"item_ultimate_scepter_2",
			"item_wind_waker",
			"item_helm_of_the_dominator",
		},
		-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 6,515 matches (tools/item-builds/generate.js).
		pos_4 = {
			"item_tango",
			"item_blood_grenade",
			"item_branches",
			"item_magic_stick",
			"item_ring_of_regen",
			"item_headdress",
			"item_ring_of_basilius",
			"item_glimmer_cape",
			"item_arcane_boots",
			"item_holy_locket",
			"item_guardian_greaves",
			"item_vladmir",
			"item_pipe",
			"item_lotus_orb",
			"item_moon_shard",
			"item_ultimate_scepter_2",
		},
		-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 18,557 matches (tools/item-builds/generate.js).
		pos_5 = {
			"item_tango",
			"item_blood_grenade",
			"item_branches",
			"item_magic_stick",
			"item_faerie_fire",
			"item_headdress",
			"item_ring_of_basilius",
			"item_glimmer_cape",
			"item_arcane_boots",
			"item_holy_locket",
			"item_buckler",
			"item_vladmir",
			"item_guardian_greaves",
			"item_heart",
			"item_ultimate_scepter",
			"item_moon_shard",
			"item_ultimate_scepter_2",
		},
	},
	sell = { "item_black_king_bar", "item_quelling_blade" },
})
local tetherAbility = bot:GetAbilityByName("wisp_tether")
local spiritsAbility = bot:GetAbilityByName("wisp_spirits")
local overchargeAbility = bot:GetAbilityByName("wisp_overcharge")
local relocateAbility = bot:GetAbilityByName("wisp_relocate")
local tetherBreakAbility = bot:GetAbilityByName("wisp_tether_break")
local relocateDelayTalent = bot:GetAbilityByName("special_bonus_unique_wisp_relocate_delay")
local nearbyEnemies = {}
bot.stateTetheredHero = bot.stateTetheredHero
local function isHealing(unit)
	return HasAnyEffect(unit, "modifier_tango_heal", unpack(healingModifiers))
end
local function isFighting(hero)
	local attackedRecently = GameTime() - hero:GetLastAttackTime() < 0.33
	local attackTarget = hero:GetAttackTarget()
	return Fu.IsGoingOnSomeone(hero)
		or attackTarget ~= nil and attackTarget:GetTeam() == GetOpposingTeam() and attackedRecently
		or #hero:GetNearbyCreeps(200, true) > 2
end
local function isTethered()
	return bot:HasModifier("modifier_wisp_tether")
end
-- A unit's name without its prefix: "bloodseeker", "creep_badguys_melee", "goodguys_tower1_bot".
local function shortName(unit)
	local name = string.gsub(unit:GetUnitName() or "?", "^npc_dota_hero_", "")
	return (string.gsub(name, "^npc_dota_", ""))
end
-- A fight with heroes (#47): going on someone, hitting an enemy hero, or hit by one in the last 2s. Unlike isFighting,
-- an ally hitting creeps is not one (in lane that made every ally "fighting").
local function heroFight(hero)
	if Fu.IsGoingOnSomeone(hero) or hero:WasRecentlyDamagedByAnyHero(2.0) then
		return true
	end
	local target = hero:GetAttackTarget()
	return IsValidHero(target) and target:GetTeam() ~= hero:GetTeam() and GameTime() - hero:GetLastAttackTime() < 1
end
-- HP history for the damage rate: Io and the tethered ally, sampled every think before any early return (sampleHp).
local selfSamples = {}
local allySamples = { unit = nil, samples = {} }
-- Every other allied hero by player ID: the rescue needs a far ally's loss rate.
local allyHeroSamples = {}
-- The HP share of the enemy hero an ally hits or goes on within 900 of him, or nil.
local function preyHp(allyHero)
	local prey = allyHero:GetAttackTarget()
	if not IsValidHero(prey) and Fu.IsGoingOnSomeone(allyHero) then
		prey = Fu.GetProperTarget(allyHero)
	end
	if
		not IsValidHero(prey)
		or prey:GetTeam() == allyHero:GetTeam()
		or GetUnitToUnitDistance(allyHero, prey) > 900
		or Fu.IsSuspiciousIllusion(prey)
	then
		return nil
	end
	return Fu.GetHP(prey)
end
-- What TetherRules.CastReason / KeepReason read about an ally.
local function tetherFacts(allyHero, ioLow, laning)
	local allyHp = Fu.GetHP(allyHero)
	local loss = RelocateRules.LossRate(allyHeroSamples[allyHero:GetPlayerID()] or {})
	return {
		dist = GetUnitToUnitDistance(bot, allyHero),
		ioLow = ioLow,
		ioHp = Fu.GetHP(bot),
		ioMp = Fu.GetMP(bot),
		ioHit = bot:WasRecentlyDamagedByAnyHero(2.0),
		ioHealing = isHealing(bot),
		allyRetreating = Fu.IsRetreating(allyHero),
		allyHp = allyHp,
		allyHit = allyHero:WasRecentlyDamagedByAnyHero(2.0),
		allyTtd = loss > 0 and allyHp / loss or nil,
		allyFighting = isFighting(allyHero),
		allyHeroFight = heroFight(allyHero),
		preyHp = preyHp(allyHero),
		laning = laning,
	}
end
local function ioLowNow()
	return Fu.IsRetreating(bot) or Fu.GetHP(bot) < retreatHpThreshold
end
-- The tether-skip / tether-release lines: on a change of key, or every 10s while it stays.
local tetherLog = { key = nil, at = -999 }
local function logTether(key, line)
	local now = DotaTime()
	if key == tetherLog.key and now - tetherLog.at < 10 then
		return
	end
	tetherLog.key, tetherLog.at = key, now
	pcall(print, string.format("[SHy-WISP] t=%.0f wisp %s", now, line))
end
-- Where every living enemy hero was seen in the last 5 s, { x, y } each: what a pull may land her next to.
local function enemySpots()
	local spots = {}
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if seen ~= nil and seen.time_since_seen < 5 then
				spots[#spots + 1] = { x = seen.location.x, y = seen.location.y }
			end
		end
	end
	return spots
end
-- Every Tether order goes through here. The target stays noted until its modifier shows (ORDER_GRACE), and why= is what
-- the tether-up line prints. escaping: the target is not her tethered ally (bot.stateTetheredHero), because the outpost
-- mode and the follow step would walk her back to it.
local ORDER_GRACE = 0.5
local tetherOrder = { unit = nil, why = "-", at = -999 }
local function orderTether(unit, why, escaping)
	tetherOrder = { unit = unit, why = why, at = DotaTime() }
	bot:Action_UseAbilityOnEntity(tetherAbility, unit)
	bot.stateTetheredHero = not escaping and unit or nil
end
-- trip: Io's own support trip with no fight on ("pull" | "stack" | "ward" | "lotus" | "rune"), or nil. Then only an
-- ally in trouble (TetherRules.AllyInTrouble: hurt and in a hero fight) is tethered: a cast from 700 or more latches
-- Io back to 300 from the ally (Note0), off its camp or ward spot.
local function considerTether(trip)
	if not isTethered() and DotaTime() - tetherOrder.at > ORDER_GRACE then
		bot.stateTetheredHero = nil
	end
	if not tetherAbility:IsFullyCastable() or not tetherBreakAbility:IsHidden() then
		return BotActionDesire.None, nil
	end
	local castRange = tetherAbility:GetCastRange()
	local nearbyAllies = bot:GetNearbyHeroes(castRange, false, BotMode.None) or {}
	local ioLow = ioLowNow()
	local laning = Fu.IsInLaningPhase()
	-- Every qualifying ally, then the most hurt of them (#47, game 240: the first one in the list was a full-HP
	-- Techies). The reasons: TetherRules.CastReason (in the laning stage only to save, engage or heal an ally, or to
	-- run together; game 251).
	local candidates, why = {}, {}
	local spots = nil
	for _, allyHero in ipairs(nearbyAllies) do
		-- Tether is SPELL_IMMUNITY_ALLIES_YES: a BKB carry can be tethered (the magic-immune
		-- skip dropped Io's main fight target). Illusions of allies are skipped instead.
		if allyHero ~= bot and allyHero:IsAlive() and not allyHero:IsIllusion() then
			local facts = tetherFacts(allyHero, ioLow, laning)
			local reason = TetherRules.CastReason(facts)
			if trip ~= nil and not TetherRules.AllyInTrouble(facts.allyHp, facts.allyHeroFight) then
				reason = nil
			end
			if reason ~= nil and facts.dist >= TetherRules.LATCH_AT and facts.ioHp < TetherRules.PULL_HP then
				spots = spots or enemySpots()
				local from, to = bot:GetLocation(), allyHero:GetLocation()
				local x, y = TetherRules.LandingSpot(from.x, from.y, to.x, to.y)
				facts.landNear = TetherRules.NearestTo(x, y, spots)
				if not TetherRules.PullOk(facts) then
					logTether(
						"pull-" .. allyHero:GetUnitName(),
						string.format(
							"tether-skip why=pull reason=%s ally=%s dist=%d landNear=%d hp=%.2f",
							reason,
							shortName(allyHero),
							facts.dist,
							facts.landNear,
							facts.ioHp
						)
					)
					reason = nil
				end
			end
			if reason ~= nil then
				local coreInDanger = TetherRules.InDanger(facts) and Fu.IsCore(allyHero)
				candidates[#candidates + 1] = { hero = allyHero, hp = facts.allyHp, coreInDanger = coreInDanger }
				why[#candidates] = reason
			end
		end
	end
	local pick = RelocateRules.TetherPick(candidates)
	if pick == nil then
		if trip ~= nil then
			logTether("trip-" .. trip, "tether-skip why=trip task=" .. trip)
		end
		return BotActionDesire.None, nil
	end
	local ally = candidates[pick].hero
	if bot._wispTetherPick ~= ally then
		bot._wispTetherPick = ally
		pcall(
			print,
			string.format(
				"[SHy-WISP] t=%.0f wisp tether-pick ally=%s hp=%.2f why=%s of=%d",
				DotaTime(),
				string.gsub(ally:GetUnitName(), "npc_dota_hero_", ""),
				candidates[pick].hp,
				why[pick],
				#candidates
			)
		)
	end
	return BotActionDesire.High, ally, why[pick]
end
-- Break a tether held on a full-HP ally out of a fight when another ally in cast range is under half HP and out of a
-- fight (#47, game 240 78:07), so the next think tethers the hurt one (RelocateRules.TetherSwitch). Returns true when
-- it ordered the break. Not during a Relocate (the caller checks: the tether there is the Relocate's own).
-- coreOnly: the other reason, a core in danger while a support is on the tether (maintainer, 2026-12-26: "Io can skip
-- saving a support. core is more crucial"). It is asked before the support's own save.
local function considerTetherSwitch(coreOnly)
	local tethered = bot.stateTetheredHero
	if not isTethered() or not IsValidHero(tethered) or tetherBreakAbility == nil then
		return false
	end
	-- Not in lane: the hurt ally is in no fight, which is no lane reason (TetherRules.LaneReason), so the break would
	-- leave Io without a tether. A core in danger is one.
	local laning = Fu.IsInLaningPhase()
	if coreOnly and Fu.IsCore(tethered) or laning and not coreOnly then
		return false
	end
	local castRange = tetherAbility:GetCastRange()
	local ioLow = ioLowNow()
	local hurt, hurtHp = nil, nil
	for _, allyHero in ipairs(bot:GetNearbyHeroes(castRange, false, BotMode.None) or {}) do
		if
			allyHero ~= bot
			and allyHero ~= tethered
			and allyHero:IsAlive()
			and not allyHero:IsIllusion()
			and (hurtHp == nil or Fu.GetHP(allyHero) < hurtHp)
			and (
				not coreOnly
				or allyHero:WasRecentlyDamagedByAnyHero(2.0)
					and Fu.IsCore(allyHero)
					and TetherRules.SwitchOk(tetherFacts(allyHero, ioLow, laning))
			)
		then
			hurt, hurtHp = allyHero, Fu.GetHP(allyHero)
		end
	end
	if hurt == nil then
		return false
	end
	local now = DotaTime()
	local switch, why = RelocateRules.TetherSwitch({
		coreInDanger = coreOnly,
		tetheredHp = Fu.GetHP(tethered),
		tetheredFighting = isFighting(tethered),
		hurtHp = hurtHp,
		hurtFighting = isFighting(hurt),
		sinceSwitch = bot._wispTetherSwitchAt ~= nil and now - bot._wispTetherSwitchAt or nil,
		breakReady = not tetherBreakAbility:IsHidden() and tetherBreakAbility:IsFullyCastable(),
		tetherReady = tetherAbility:GetCooldownTimeRemaining() <= 0 and bot:GetMana() >= tetherAbility:GetManaCost(),
	})
	if not switch then
		return false
	end
	bot._wispTetherSwitchAt = now
	bot._wispTetherBreakAt = now
	pcall(
		print,
		string.format(
			"[SHy-WISP] t=%.0f wisp tether-switch from=%s fromHp=%.2f to=%s toHp=%.2f dist=%d why=%s",
			now,
			string.gsub(tethered:GetUnitName(), "npc_dota_hero_", ""),
			Fu.GetHP(tethered),
			string.gsub(hurt:GetUnitName(), "npc_dota_hero_", ""),
			hurtHp,
			GetUnitToUnitDistance(bot, hurt),
			why
		)
	)
	bot:Action_UseAbility(tetherBreakAbility)
	bot.stateTetheredHero = nil
	return true
end
-- What a spell costs now: 0 while it is not learned (or, with ready, while it is on cooldown).
local function costOf(ability, ready)
	if ability == nil or not ability:IsTrained() or ready and ability:GetCooldownTimeRemaining() > 0 then
		return 0
	end
	return ability:GetManaCost()
end
local function considerOvercharge()
	if not overchargeAbility:IsFullyCastable() then
		return BotActionDesire.None
	end
	local ally = bot.stateTetheredHero
	if not isTethered() or not IsValidHero(ally) then
		return BotActionDesire.None
	end
	-- In lane only on an ally that goes on a hurt hero (WispManaRules.OverchargeCast; game 251).
	local laning = Fu.IsInLaningPhase()
	local cast = WispManaRules.OverchargeCast({
		laning = laning,
		allyFighting = isFighting(ally),
		preyHp = laning and preyHp(ally) or nil,
		engageHp = TetherRules.ENGAGE_HP,
	})
	return cast and BotActionDesire.High or BotActionDesire.None
end
-- The nearest real enemy hero in sight, and whether Io is chased by one (TetherRules.Chased).
local function nearestEnemy()
	local near = nil
	for _, enemyHero in ipairs(nearbyEnemies) do
		if IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if near == nil or dist < near then
				near = dist
			end
		end
	end
	return near
end
local function chasedNow()
	if #nearbyEnemies == 0 then
		return false
	end
	local hp, loss = Fu.GetHP(bot), RelocateRules.LossRate(selfSamples)
	return TetherRules.Chased({
		retreating = Fu.IsRetreating(bot),
		enemyDist = nearestEnemy(),
		hit = bot:WasRecentlyDamagedByAnyHero(2.0),
		hp = hp,
		ttd = loss > 0 and hp / loss or nil,
	})
end
-- A real fight in lane, for the Spirits' mana: she is chased, or an ally within 1200 is being saved or goes on a hurt
-- hero (the Tether's own reasons).
local function laneFight()
	if chasedNow() then
		return true
	end
	for _, allyHero in ipairs(bot:GetNearbyHeroes(1200, false, BotMode.None) or {}) do
		if allyHero ~= bot and allyHero:IsAlive() and not allyHero:IsIllusion() then
			local reason = TetherRules.LaneReason(tetherFacts(allyHero, false, true))
			if reason == "save" or reason == "engage" then
				return true
			end
		end
	end
	return false
end
local function considerSpirits()
	if not spiritsAbility:IsFullyCastable() then
		return BotActionDesire.None
	end
	-- An enemy hero the Spirits can reach (WispManaRules.REACH); in lane a harass cast also needs him where the circle
	-- hits and keeps the mana for a Tether and the next fight (game 251: 25% mana at 5:25).
	local dist = nearestEnemy()
	if dist ~= nil and dist <= WispManaRules.REACH then
		local laning = Fu.IsInLaningPhase()
		local cast, why = WispManaRules.SpiritsCast({
			dist = dist,
			laning = laning,
			fight = laning and laneFight(),
			mana = bot:GetMana(),
			spiritsCost = spiritsAbility:GetManaCost(),
			tetherCost = costOf(tetherAbility),
			relocateCost = costOf(relocateAbility, true),
		})
		bot._wispSpiritsWhy = why
		if cast then
			return BotActionDesire.High
		end
	end
	if #bot:GetNearbyNeutralCreeps(500, true) >= spiritsMinCreeps and Fu.GetMP(bot) > spiritsManaThreshold then
		return BotActionDesire.Moderate
	end
	return BotActionDesire.None
end
-- Relocate (#47). The rules and the game-file values are in bots/lib/systems/relocate_rules.lua.
local function relocateDelay()
	local talent = relocateDelayTalent ~= nil and relocateDelayTalent:IsTrained()
	return RelocateRules.CastDelay(relocateAbility:GetLevel(), talent)
end
local function nearOwnFountain(unit)
	return unit:HasModifier("modifier_fountain_aura_buff") or Fu.GetDistanceFromAllyFountain(unit) < 2500
end
local function enemyHeroCount(unit, radius)
	return #(unit:GetNearbyHeroes(radius, true, BotMode.None) or {})
end
local function sampleHp()
	local now = DotaTime()
	for _, hero in ipairs(GetUnitList(UnitType.AlliedHeroes)) do
		if IsValidHero(hero) and hero ~= bot and not hero:IsIllusion() then
			local id = hero:GetPlayerID()
			allyHeroSamples[id] = RelocateRules.AddSample(allyHeroSamples[id] or {}, now, Fu.GetHP(hero))
		end
	end
	if bot:IsAlive() then
		RelocateRules.AddSample(selfSamples, now, Fu.GetHP(bot))
	else
		selfSamples = {}
	end
	local ally = bot.stateTetheredHero
	if not isTethered() or not IsValidHero(ally) then
		allySamples = { unit = nil, samples = {} }
		return
	end
	if allySamples.unit ~= ally then
		allySamples = { unit = ally, samples = {} }
	end
	RelocateRules.AddSample(allySamples.samples, now, Fu.GetHP(ally))
end
-- The save to the fountain: the tethered ally (or Io) would not last the cast delay at the HP it is losing, or is
-- focused at low HP. Only with the tether up and the ally well inside the 1000 tether radius (the ally comes along
-- only if still tethered when the teleport happens), never for an ally already at the fountain or in a TP channel.
local function considerRelocateSave()
	if not relocateAbility:IsFullyCastable() or not isTethered() then
		return nil
	end
	local ally = bot.stateTetheredHero
	if not IsValidHero(ally) or GetUnitToUnitDistance(bot, ally) > RelocateRules.TETHER_SAFE then
		return nil
	end
	if
		nearOwnFountain(bot)
		or nearOwnFountain(ally)
		or bot:HasModifier("modifier_teleporting")
		or ally:HasModifier("modifier_teleporting")
	then
		return nil
	end
	local delay = relocateDelay()
	local unit, who = ally, "ally"
	-- The short-window loss (RelocateRules.ShortLoss) reads a burst sooner than the 1.25s rate (game 216, #199).
	local rate = RelocateRules.LossRate(allySamples.samples)
	local short = RelocateRules.ShortLoss(allySamples.samples)
	local allyEnemies = enemyHeroCount(ally, 1200)
	local needed, why, ttd, ramp = RelocateRules.SaveNeeded(Fu.GetHP(ally), rate, delay, allyEnemies, short)
	if needed and RelocateRules.SkipsSupport(Fu.IsCore(ally), Fu.GetHP(ally), allyEnemies) then
		-- A support that will be dead before the teleport: Io keeps Relocate for a core. Once per 5s per bot.
		needed = false
		local now = DotaTime()
		if now >= (bot._wispSkipSupportAt or -999) then
			bot._wispSkipSupportAt = now + 5
			print(
				string.format(
					"[SHy-WISP] t=%.0f wisp relocate-skip why=support ally=%s hp=%.2f enemies=%d would=%s",
					now,
					shortName(ally),
					Fu.GetHP(ally),
					allyEnemies,
					why
				)
			)
		end
	end
	if not needed and why == "too-late" then
		-- The ally dies before the delay ends (game 231): Io keeps Relocate. Once per 5s per bot.
		local now = DotaTime()
		if now >= (bot._wispSaveTooLateAt or -999) then
			bot._wispSaveTooLateAt = now + 5
			local name = string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")
			print(
				string.format(
					"[SHy-WISP] t=%.0f relocate-skip why=too-late ally=%s hp=%.2f ttd=%.1f delay=%.1f",
					now,
					name,
					Fu.GetHP(ally),
					ttd,
					delay
				)
			)
		end
	end
	-- The enemy hero units within 1200 that SaveNeeded counted (the cast line's enemiesNear=, #658 D3).
	local enemiesNear = allyEnemies
	if not needed then
		unit, who = bot, "self"
		rate = RelocateRules.LossRate(selfSamples)
		short = RelocateRules.ShortLoss(selfSamples)
		enemiesNear = enemyHeroCount(bot, 1200)
		needed, why, ttd, ramp = RelocateRules.SaveNeeded(Fu.GetHP(bot), rate, delay, enemiesNear, short)
	end
	if not needed then
		return nil
	end
	return {
		kind = "save",
		why = who .. "-" .. why,
		ally = ally,
		hp = Fu.GetHP(unit),
		dps = rate * unit:GetMaxHealth(),
		-- The short-window HP/s and its loss steps when SaveNeeded used it (the cast line's ramp=).
		ramp = ramp and string.format("%.0f/%d", short.rate * unit:GetMaxHealth(), short.drops) or nil,
		ttd = ttd,
		delay = delay,
		enemiesNear = enemiesNear,
		target = GetTeamFountainTpPoint(),
	}
end
local function considerRelocate()
	if not relocateAbility:IsFullyCastable() then
		return nil
	end
	-- Io's own escape at 20%, tethered or not (the save above covers the tethered ally; when it can't, e.g. the ally
	-- is out of range, Io still gets out).
	if #nearbyEnemies >= 1 and Fu.GetHP(bot) < relocateHpThreshold then
		return {
			-- A tethered ally comes along: the same fountain stay and return decision as the save.
			kind = "save",
			why = "self-low",
			ally = isTethered() and IsValidHero(bot.stateTetheredHero) and bot.stateTetheredHero or nil,
			hp = Fu.GetHP(bot),
			dps = RelocateRules.LossRate(selfSamples) * bot:GetMaxHealth(),
			delay = relocateDelay(),
			target = GetTeamFountainTpPoint(),
		}
	end
	-- The far-teamfight join moved into considerOffense (the numbers guard and the partner apply to it too).
	return nil
end
-- Offensive Relocate (#47): onto a far ally being ganked ("rescue", maintainer 2026-11-22, like Nature's Prophet's
-- save-teleport) or in a far teamfight ("join", the old rule). A healthy, ready partner near Io is tethered first
-- when there is one (it comes along and adds to the numbers); without one Io goes alone. Every offensive cast checks
-- the numbers (RelocateRules.NumbersOk) at cast time only: the cast is committed, nothing can be re-checked when the
-- delay ends. Pure rules: RelocateRules.RescueCheck / NumbersOk / PartnerScore.
local offenseState = nil
local skipLogState = { key = nil, at = -999 }
-- A skip line on change, or every 10s while it stays the same.
local function logSkip(key, line)
	local now = DotaTime()
	if key == skipLogState.key and now - skipLogState.at < 10 then
		return
	end
	skipLogState.key = key
	skipLogState.at = now
	print(string.format("[SHy-WISP] t=%.0f wisp %s", now, line))
end
-- Damage / disable spells castable now (cooldown and mana), and whether the ultimate is one of them.
local function readyFightSpells(hero)
	local count, ultReady = 0, false
	for slot = 0, 5 do
		local ability = hero:GetAbilityInSlot(slot)
		if
			ability ~= nil
			and not ability:IsNull()
			and ability:IsTrained()
			and not ability:IsPassive()
			and not ability:IsToggle()
			and not ability:IsHidden()
			and ability:IsFullyCastable()
			and (
				bit.band(ABILITY_TARGET_TEAM_ENEMY, ability:GetTargetTeam() or 0) ~= 0
				or (ability:GetAbilityDamage() or 0) > 0
			)
		then
			count = count + 1
			if ability:IsUltimate() then
				ultReady = true
			end
		end
	end
	return count, ultReady
end
local function bestRescuePartner()
	local best, bestScore, bestReady = nil, nil, 0
	for _, hero in ipairs(GetUnitList(UnitType.AlliedHeroes)) do
		local dist = IsValidHero(hero) and GetUnitToUnitDistance(bot, hero) or math.huge
		-- Already tethered: only the tethered ally can come (a new tether would wait for the break).
		local tetherOk = not isTethered() or hero == bot.stateTetheredHero
		if hero ~= bot and dist <= RelocateRules.TETHER_CAST_RANGE and tetherOk and not hero:IsIllusion() then
			local readySpells, ultReady = readyFightSpells(hero)
			local score = RelocateRules.PartnerScore({
				hp = Fu.GetHP(hero),
				dist = dist,
				ultReady = ultReady,
				readySpells = readySpells,
				channeling = hero:IsChanneling(),
				inFight = enemyHeroCount(hero, 1200) > 0 or hero:WasRecentlyDamagedByAnyHero(2),
				laneUnderTower = #(hero:GetNearbyTowers(900, false) or {}) > 0
					and #(hero:GetNearbyLaneCreeps(900, true) or {}) >= 3,
			})
			if score ~= nil and (bestScore == nil or score > bestScore) then
				best, bestScore, bestReady = hero, score, readySpells
			end
		end
	end
	return best, bestReady
end
-- Enemy heroes alive and seen near loc in the last maxAge seconds (default 5; the last-seen list, not only the
-- visible ones), and their centre.
local function enemiesSeenNear(loc, radius, maxAge)
	maxAge = maxAge or 5.0
	local count, sumX, sumY = 0, 0, 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local lastSeen = info ~= nil and info[1] or nil
			if
				lastSeen ~= nil
				and lastSeen.time_since_seen < maxAge
				and Fu.GetLocationToLocationDistance(loc, lastSeen.location) <= radius
			then
				count = count + 1
				sumX = sumX + lastSeen.location.x
				sumY = sumY + lastSeen.location.y
			end
		end
	end
	if count == 0 then
		return 0, nil
	end
	return count, Vector(sumX / count, sumY / count, loc.z)
end
-- Our side after the landing: Io, the hero it brings, and allied heroes near the landing point.
local function oursAt(loc, taking)
	local count = taking ~= nil and 2 or 1
	for _, hero in ipairs(GetUnitList(UnitType.AlliedHeroes)) do
		if
			IsValidHero(hero)
			and hero ~= bot
			and hero ~= taking
			and not hero:IsIllusion()
			and GetUnitToLocationDistance(hero, loc) <= 1200
		then
			count = count + 1
		end
	end
	return count
end
-- 300 behind the ally on our side: away from the enemies' centre, or toward our fountain when none are seen.
local function landingPoint(ally, centre)
	local allyLoc = ally:GetLocation()
	if centre == nil or Fu.GetLocationToLocationDistance(allyLoc, centre) < 50 then
		return Fu.AdjustLocationWithOffsetTowardsFountain(allyLoc, 300)
	end
	return Fu.GetXUnitsTowardsLocation2(allyLoc, allyLoc + (allyLoc - centre), 300)
end
-- Player ID -> time until which a too-late verdict on that ally holds (RelocateRules.RESCUE_TOO_LATE_HOLD).
local rescueTooLateUntil = {}
local function rescueCheck(hero, delay)
	return RelocateRules.RescueCheck({
		hp = Fu.GetHP(hero),
		dps = RelocateRules.LossRate(allyHeroSamples[hero:GetPlayerID()] or {}),
		delay = delay,
		damaged = hero:WasRecentlyDamagedByAnyHero(1.5),
		enemies = enemyHeroCount(hero, 1200),
		alliesThere = math.max(0, #(hero:GetNearbyHeroes(1200, false, BotMode.None) or {}) - 1),
	})
end
-- A far ally to go to: ganked (RescueCheck) or in a teamfight (the old join rule: in a fight and hit by a hero). A
-- ganked core goes before everybody else, then the first one found.
local function findOffenseTarget(delay)
	local now = DotaTime()
	local first = nil
	local tooLate, tooLateTtd, held = nil, nil, false
	for _, hero in ipairs(GetUnitList(UnitType.AlliedHeroes)) do
		if
			IsValidHero(hero)
			and hero ~= bot
			and not hero:IsIllusion()
			and GetUnitToUnitDistance(bot, hero) > RelocateRules.RESCUE_MIN_DIST
			and not nearOwnFountain(hero)
			and not hero:HasModifier("modifier_teleporting")
		then
			local id = hero:GetPlayerID()
			local ok, why, ttd = rescueCheck(hero, delay)
			local holding = now < (rescueTooLateUntil[id] or -999)
			if ok and not holding then
				local plan = { ally = hero, kind = "rescue", ttd = ttd }
				if Fu.IsCore(hero) then
					return plan
				end
				first = first or plan
			elseif why == "too-late" or holding then
				if why == "too-late" then
					rescueTooLateUntil[id] = now + RelocateRules.RESCUE_TOO_LATE_HOLD
				end
				tooLate, tooLateTtd, held = hero, ttd, why ~= "too-late"
			elseif first == nil and Fu.IsInTeamFight(hero, 1200) and hero:WasRecentlyDamagedByAnyHero(2) then
				first = { ally = hero, kind = "join", ttd = ttd }
			end
		end
	end
	if first ~= nil then
		return first
	end
	if tooLate ~= nil then
		logSkip(
			"too-late",
			string.format(
				"rescue-skip why=too-late ally=%s hp=%.2f ttd=%s delay=%.2f held=%s",
				tooLate:GetUnitName(),
				Fu.GetHP(tooLate),
				tooLateTtd ~= nil and string.format("%.1f", tooLateTtd) or "-",
				delay,
				tostring(held)
			)
		)
	end
	return nil
end
-- One offensive step: tether a partner first when one qualifies, then Relocate onto the landing point when the
-- numbers allow. Returns "tether", partner | "relocate", plan | nil.
local function considerOffense()
	if not relocateAbility:IsFullyCastable() or enemyHeroCount(bot, 1200) > 0 then
		offenseState = nil
		return nil
	end
	local now = DotaTime()
	if now < (bot._wispOffenseScanAt or -999) then
		return nil
	end
	bot._wispOffenseScanAt = now + 0.3
	local delay = relocateDelay()
	local target = findOffenseTarget(delay)
	if target == nil then
		offenseState = nil
		return nil
	end
	if offenseState == nil or offenseState.ally ~= target.ally then
		local partner, ready = bestRescuePartner()
		offenseState = { ally = target.ally, partner = partner, ready = ready, at = now }
	end
	local partner = offenseState.partner
	if partner ~= nil and not IsValidHero(partner) then
		partner = nil
	end
	if partner ~= nil and not (isTethered() and bot.stateTetheredHero == partner) then
		if now - offenseState.at <= 3 and tetherAbility:IsFullyCastable() and tetherBreakAbility:IsHidden() then
			return "tether", partner
		end
		-- The tether didn't come up in 3s (or can't be cast): go alone.
		logSkip("tether-failed", "rescue-skip why=tether-failed partner=" .. partner:GetUnitName())
		offenseState.partner = nil
		partner = nil
	end
	if partner ~= nil and GetUnitToUnitDistance(bot, partner) > RelocateRules.TETHER_SAFE then
		if now - offenseState.at <= 3 then
			return nil
		end
		offenseState.partner = nil
		partner = nil
	end
	-- Whoever is tethered and close comes along (the tooltip: the tethered ally teleports with Io).
	local taking = nil
	if
		isTethered()
		and IsValidHero(bot.stateTetheredHero)
		and GetUnitToUnitDistance(bot, bot.stateTetheredHero) <= RelocateRules.TETHER_SAFE
	then
		taking = bot.stateTetheredHero
	end
	local ally = target.ally
	local enemies, centre = enemiesSeenNear(ally:GetLocation(), 1200)
	local landing = landingPoint(ally, centre)
	local ours = oursAt(landing, taking)
	local takingName = taking ~= nil and taking:GetUnitName() or "none"
	if not RelocateRules.NumbersOk(ours, enemies) then
		logSkip(
			"outnumbered",
			string.format(
				"relocate-skip why=outnumbered kind=%s ally=%s ours=%d enemies=%d partner=%s",
				target.kind,
				ally:GetUnitName(),
				ours,
				enemies,
				takingName
			)
		)
		return nil
	end
	if target.kind == "rescue" then
		print(
			string.format(
				"[SHy-WISP] t=%.0f wisp relocate-rescue ally=%s partner=%s enemies=%d ttd=%s partnerReady=%d",
				now,
				ally:GetUnitName(),
				takingName,
				enemies,
				target.ttd ~= nil and string.format("%.1f", target.ttd) or "-",
				taking ~= nil and (offenseState.ready or 0) or 0
			)
		)
	end
	offenseState = nil
	return "relocate",
		{
			kind = target.kind,
			why = target.kind,
			ally = taking,
			hp = Fu.GetHP(ally),
			dps = RelocateRules.LossRate(allyHeroSamples[ally:GetPlayerID()] or {}) * ally:GetMaxHealth(),
			ttd = target.ttd,
			delay = delay,
			target = landing,
			ours = ours,
			enemies = enemies,
			toName = ally:GetUnitName(),
			-- the ally Io goes to: the result line says whether it lived (relocate-result target= targetDied=)
			toUnit = ally,
		}
end
local relocateState = nil
local function unitName(unit)
	if unit ~= nil and not unit:IsNull() then
		return unit:GetUnitName()
	end
	return "none"
end
local function unitAlive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end
-- What kept a pending order from being sent this think, or nil when Io could cast: the parts of Fu.CanNotUseAbility
-- one by one ("own" = Io busy with an order or cast of its own), so the order lines show which one it was.
local function castBlock()
	if not relocateAbility:IsFullyCastable() then
		return "nocast"
	end
	if bot:IsSilenced() then
		return "silenced"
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
	if bot:IsCastingAbility() or bot:IsUsingAbility() or bot:IsChanneling() or Fu.HasQueuedAction(bot) then
		return "own"
	end
	if Fu.CanNotUseAbility(bot) then
		return "other"
	end
	return nil
end
-- "silenced:3,own:2" from a count table, "-" when empty (sorted, so lines compare across games).
local function countText(counts)
	local keys = {}
	for key in pairs(counts or {}) do
		keys[#keys + 1] = tostring(key)
	end
	if #keys == 0 then
		return "-"
	end
	table.sort(keys)
	local parts = {}
	for _, key in ipairs(keys) do
		parts[#parts + 1] = key .. ":" .. tostring(counts[key])
	end
	return table.concat(parts, ",")
end
-- The order hold (RelocateRules.ORDER_HOLD_AFTER) ends with the order: cast, lost or dropped.
local function releaseOrderHold(state)
	if state ~= nil and state.holdUntil ~= nil then
		if bot._castHoldUntil == state.holdUntil then
			bot._castHoldUntil = nil
		end
		state.holdUntil = nil
	end
	-- The glimmer hold (glimmerHold below) is held the same way.
	if state ~= nil and state.glimmerHoldUntil ~= nil then
		if bot._castHoldUntil == state.glimmerHoldUntil then
			bot._castHoldUntil = nil
		end
		state.glimmerHoldUntil = nil
	end
end
local function logOrderDropped(state, why)
	print(
		string.format(
			"[SHy-WISP] t=%.0f wisp relocate-order-dropped why=%s kind=%s to=%s sends=%d waited=%.1f free=%.1f held=%.1f blocked=%s",
			DotaTime(),
			why,
			state.why,
			state.toName or "fountain",
			state.sends or 0,
			DotaTime() - state.orderAt,
			state.free or 0,
			state.held or 0,
			countText(state.blocked)
		)
	)
end
local function issueRelocate(plan)
	-- A save replaces an offensive order that has not gone out yet (the save is the urgent one).
	if
		relocateState ~= nil
		and not relocateState.confirmed
		and plan.kind == "save"
		and relocateState.kind ~= "save"
	then
		logOrderDropped(relocateState, "save-first")
		releaseOrderHold(relocateState)
		relocateState = nil
	end
	bot:Action_UseAbilityOnLocation(relocateAbility, plan.target)
	if relocateState == nil then
		plan.orderAt = DotaTime()
		plan.allyName = unitName(plan.ally)
		plan.sends = 1
		plan.lastTickAt = plan.orderAt
		plan.maxGap = 0
		-- Seconds Io could cast since the first order, seconds of order hold used, ticks not sent by cause, and Io's
		-- action type seen before each re-send. acts: without the hold (the mode Think of this frame ran just before,
		-- so it shows the mode's own order whether or not the cast stood); actsHeld: under the hold since the last
		-- re-send (6 = our cast still stood, anything else replaced it although the Lua modes were held).
		plan.free = 0
		plan.held = 0
		plan.blocked = {}
		plan.acts = {}
		plan.actsHeld = {}
		relocateState = plan
	end
end
-- RelocateRules.PendingVerdict for an order still waiting to go out: "lost" / "disabled" / a drop reason, or nil to
-- send it again. A save goes on unless the ally it was for died; an offensive one stops when the ally it goes to died,
-- an enemy hero came near Io (Io's own danger comes first), or the rescue became too late (RescueCheck, the verdict
-- held as usual).
local function pendingVerdict(state, now)
	local offensive = state.kind ~= "save"
	local tooLate = false
	if state.kind == "rescue" and unitAlive(state.toUnit) then
		local _, why = rescueCheck(state.toUnit, state.delay)
		tooLate = why == "too-late"
	end
	local allySave = string.sub(state.why or "", 1, 5) == "ally-"
	local allyAlive = unitAlive(state.ally)
	local selfNeeded = false
	local selfWhy
	if allySave and not allyAlive then
		selfNeeded, selfWhy = RelocateRules.SaveNeeded(
			Fu.GetHP(bot),
			RelocateRules.LossRate(selfSamples),
			state.delay,
			enemyHeroCount(bot, 1200),
			RelocateRules.ShortLoss(selfSamples)
		)
	end
	local verdict = RelocateRules.PendingVerdict({
		kind = state.kind,
		allySave = allySave,
		allyAlive = allyAlive,
		selfNeeded = selfNeeded,
		targetAlive = unitAlive(state.toUnit),
		enemyNear = offensive and enemyHeroCount(bot, 1200) > 0,
		tooLate = tooLate,
		free = state.free or 0,
		total = now - state.orderAt,
	})
	if verdict == "too-late" then
		rescueTooLateUntil[state.toUnit:GetPlayerID()] = now + RelocateRules.RESCUE_TOO_LATE_HOLD
	elseif verdict == nil and selfNeeded then
		-- The ally died; the order goes on as Io's own save (the cast line shows why=self-...).
		state.why = "self-" .. tostring(selfWhy)
	end
	return verdict
end
local function heroesNear(listType, loc, radius, skipA, skipB)
	local count = 0
	for _, hero in ipairs(GetUnitList(listType)) do
		if
			IsValidHero(hero)
			and hero ~= skipA
			and hero ~= skipB
			and not hero:IsIllusion()
			and GetUnitToLocationDistance(hero, loc) <= radius
		then
			count = count + 1
		end
	end
	return count
end
-- For RelocateRules.ChaseStays: is an ally after an enemy hero now, the allied heroes near it (not Io, not itself), the
-- real enemy heroes near it (visible, or more by the last 5s) and the HP share of the one in sight.
local function chaseRead(ally)
	local location = ally:GetLocation()
	local visible = Fu.GetEnemiesNearLoc(location, 1200)
	local seen = enemiesSeenNear(location, 1200)
	local target = ally:GetAttackTarget()
	local hitsHero = IsValidHero(target) and target:GetTeam() ~= bot:GetTeam()
	return {
		chasing = #visible > 0 and (hitsHero or Fu.IsGoingOnSomeone(ally)),
		alliesThere = heroesNear(UnitType.AlliedHeroes, location, 1200, bot, ally),
		enemiesThere = math.max(#visible, seen),
		preyHp = visible[1] ~= nil and Fu.GetHP(visible[1]) or nil,
	}
end
-- Seconds to Io's return: the return modifier when the API shows it, else the timer from the cast.
local function returnLeft(state, now)
	local ok, left = pcall(function()
		local index = bot:GetModifierByName("modifier_wisp_relocate_return")
		if index ~= nil and index >= 0 then
			return bot:GetModifierRemainingDuration(index)
		end
		return nil
	end)
	-- Only a plausible read (0..12.5s); a 0 or negative read would decide right after the arrival.
	if ok and type(left) == "number" and left > 0 and left <= RelocateRules.RETURN_TIME + 0.5 then
		return left, "modifier"
	end
	return state.returnAt - now, "timer"
end
local function clearRelocate()
	releaseOrderHold(relocateState)
	relocateState = nil
	TeamMemory.Set(bot:GetTeam(), "wispRelocate", nil)
end
-- Relocate is cancelled when Io is disabled during the cast delay (abilities_english, wisp_relocate Note1).
-- Returns the first disable seen while a pending Relocate is in its cast delay, or nil.
local function disableDuringCast()
	if bot:IsStunned() then
		return "stunned"
	end
	if bot:IsHexed() then
		return "hexed"
	end
	if bot:IsSilenced() then
		return "silenced"
	end
	if bot:IsRooted() then
		return "rooted"
	end
	if bot:HasModifier("modifier_wind_waker") or bot:HasModifier("modifier_eul_cyclone") then
		return "cycloned"
	end
	return nil
end
-- Enemy heroes at the spot Io returns to: the visible ones, or more by the last-seen info since Io left (2s before the
-- teleport on). Games 071 t=1164 and 073 t=1272: the allies there had died, the spot was fogged, the visible count was
-- low, and "keep" sent both back into 4-5 enemies (both dead 4-7s later). Returns the count, visible, seen.
local function enemiesAtReturn(state, now)
	local visible = heroesNear(UnitType.EnemyHeroes, state.origin, 1500)
	local seen = enemiesSeenNear(state.origin, 1500, now - state.teleportAt + 2)
	return math.max(visible, seen), visible, seen
end
-- Glimmer Cape on Io herself before the return (RelocateRules.GlimmerReturn), ordered again every think until its
-- cooldown shows the cast: a single order can be lost (see the pending Relocate above). Returns true when it ordered.
-- Line (once per Relocate): [SHy-WISP] relocate-glimmer cast=true|false why= left= enemies= hp= mana=.
local function glimmerBeforeReturn(state, now, left)
	if state.glimmerDone or left > RelocateRules.GLIMMER_LEAD then
		return false
	end
	local glimmer = Fu.GetComboItem(bot, "item_glimmer_cape")
	local cast = state.glimmerOrdered == true and glimmer ~= nil and glimmer:GetCooldownTimeRemaining() > 0
	local order, why = false, "cast"
	if not cast then
		state.glimmerEnemies = enemiesAtReturn(state, now)
		order, why = RelocateRules.GlimmerReturn({
			left = left,
			have = glimmer ~= nil,
			ready = glimmer ~= nil and glimmer:IsFullyCastable(),
			on = bot:HasModifier("modifier_item_glimmer_cape_fade"),
			enemies = state.glimmerEnemies,
		})
	end
	if order then
		state.glimmerOrdered = true
		state.glimmerOrderAt = state.glimmerOrderAt or now
		-- The glimmer hold from the first order on: a mode's attack-move in the next frame would break the fade.
		state.glimmerHoldUntil = now + RelocateRules.GLIMMER_HOLD_STEP
		bot._castHoldUntil = math.max(bot._castHoldUntil or -1, state.glimmerHoldUntil)
		bot:Action_UseAbilityOnEntity(glimmer, bot)
		return true
	end
	-- Not cast yet: an enemy may still show up at the spot, the mana or the cooldown may come back, until the last moment.
	if not cast and why ~= "late" and why ~= "no-item" then
		state.glimmerWhy = why
		return false
	end
	state.glimmerDone = true
	state.glimmerCast = cast
	-- The fade grace of the glimmer hold counts from here: the cooldown can show the cast a few thinks after the order.
	state.glimmerCastAt = cast and now or nil
	print(
		string.format(
			"[SHy-WISP] t=%.0f wisp relocate-glimmer cast=%s why=%s left=%.1f enemies=%d hp=%.2f mana=%.0f",
			now,
			tostring(cast),
			why == "late" and (state.glimmerWhy or why) or why,
			left,
			state.glimmerEnemies or 0,
			Fu.GetHP(bot),
			bot:GetMana()
		)
	)
	return false
end
-- Was Io's current order an attack (Valve's attack mode is not held by the cast hold; our move replaces it)?
local function attackOrderNow()
	local ok, action = pcall(function()
		return bot:GetCurrentActionType()
	end)
	if not ok or action == nil then
		return false
	end
	return (BOT_ACTION_TYPE_ATTACK ~= nil and action == BOT_ACTION_TYPE_ATTACK)
		or (BOT_ACTION_TYPE_ATTACKMOVE ~= nil and action == BOT_ACTION_TYPE_ATTACKMOVE)
end
-- Why the Cape's invisibility is gone (diagnosis, #47). Games 258-305: 9 of 102 glimmer holds ended with
-- invisible=false, all why=landed, so the Cape's modifier was still on her while IsInvisible() read false. Leads, none
-- proven: an enemy Dust within its 1050 radius (game 261 t=2034, 955 away), an enemy line that saw True Sight on her
-- (305 t=4748 sentry-skip why=true-sight), an enemy Dust in the same second (288 t=2432). Checked on the hold's thinks
-- only, at most one line of each kind per Relocate: "never" when the invisibility has not come once the fade can be
-- over (RelocateRules.GlimmerNeverDue), "hidden" when it goes from on to off (also after a "never": game 439 t=2877
-- printed "never" at the landing of a late Cape, and nothing of what came after). The reveal modifier names are the
-- ones hero_templar_assassin.lua reads (X.MeldRevealed), unverified there too. towerDist: the nearest enemy tower
-- (RelocateRules.CapeHidden), -1 when none within 1600.
-- Line: [SHy-WISP] glimmer-lost after=hidden|never sinceReturn= cape= truesight= dust= towerDist= action= ability=
-- hitAgo= mods=.
local function enemyTowerDist()
	local nearest = -1
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local distance = GetUnitToUnitDistance(bot, tower)
			if nearest < 0 or distance < nearest then
				nearest = distance
			end
		end
	end
	return nearest
end
local function glimmerLost(state, h, now)
	if bot:IsInvisible() then
		h.seen = true
		return
	end
	local kind = "hidden"
	if not h.seen then
		if not RelocateRules.GlimmerNeverDue(now, state.returnAt, state.glimmerCastAt or state.glimmerOrderAt) then
			return
		end
		kind = "never"
	end
	h.lost = h.lost or {}
	if h.lost[kind] then
		return
	end
	h.lost[kind] = true
	local active = bot:GetCurrentActiveAbility()
	local mods = {}
	-- The whole list (a late-game Io carries about 14), so a reveal applied last is not cut off.
	for i = 0, math.min(bot:NumModifiers(), 40) - 1 do
		local name = bot:GetModifierName(i)
		if name ~= nil and name ~= "" then
			mods[#mods + 1] = (string.gsub(name, "^modifier_", ""))
		end
	end
	print(
		string.format(
			"[SHy-WISP] t=%.0f wisp glimmer-lost after=%s sinceReturn=%.1f cape=%s truesight=%s dust=%s towerDist=%.0f"
				.. " action=%s ability=%s hitAgo=%.1f mods=%s",
			now,
			kind,
			now - state.returnAt,
			tostring(bot:HasModifier("modifier_item_glimmer_cape_fade")),
			tostring(bot:HasModifier("modifier_truesight")),
			tostring(bot:HasModifier("modifier_item_dustofappearance")),
			enemyTowerDist(),
			tostring(bot:GetCurrentActionType()),
			(active ~= nil and active.GetName ~= nil) and active:GetName() or "-",
			math.min(bot:TimeSinceDamagedByAnyHero(), 99),
			#mods > 0 and table.concat(mods, ",") or "-"
		)
	)
end
-- Is Io hidden by her Cape now, or did an enemy reveal her (RelocateRules.CapeHidden)? Returns the text of the
-- hidden= reveal= towerDist= fields of the glimmer-hold end and relocate-back lines.
local function capeVerdict(state)
	local cast = state.glimmerCast == true
	local towerDist = cast and enemyTowerDist() or -1
	local hidden, reveal = RelocateRules.CapeHidden({
		cast = cast,
		invisible = bot:IsInvisible(),
		dust = bot:HasModifier("modifier_item_dustofappearance"),
		truesight = bot:HasModifier("modifier_truesight"),
		towerDist = towerDist,
	})
	return string.format("hidden=%s reveal=%s towerDist=%.0f", hidden, reveal, towerDist)
end
-- The glimmer hold (RelocateRules.GlimmerHold): while Io's own Cape fades or hides her around the return, move orders
-- only. The cast hold (bot._castHoldUntil, renewed every think) skips our Lua mode Thinks (OhaCastGuard) and the item
-- think, which calls X.CastHoldTick and so this; Io's own casts wait as this returns true. The move goes out after the
-- mode Think of the frame, so it also replaces an attack from Valve's attack mode. She walks to the ally who comes
-- along on the tether (it holds), else stands until the return and walks home after it. Returns true when it ordered.
-- Lines (once per Relocate): [SHy-WISP] glimmer-hold start left= tethered= and glimmer-hold end why= secs= moves=
-- attacks= atReturn= invisible= hidden= reveal= towerDist= (attacks: thinks that found an attack order to replace;
-- atReturn: invisible at the first think after the return; hidden, reveal: capeVerdict).
local function glimmerHold(state, now)
	local hold, why = RelocateRules.GlimmerHold({
		ordered = state.glimmerOrdered == true,
		orderAt = state.glimmerCastAt or state.glimmerOrderAt,
		done = state.glimmerDone == true,
		cast = state.glimmerCast == true,
		on = bot:IsInvisible() or bot:HasModifier("modifier_item_glimmer_cape_fade"),
		alive = bot:IsAlive(),
		now = now,
		returnAt = state.returnAt,
	})
	local h = state.glimmerHoldLog
	if h ~= nil and not h.ended then
		glimmerLost(state, h, now)
	end
	-- Once ended it stays ended (one start and one end line per Relocate).
	if not hold or (h ~= nil and h.ended) then
		releaseOrderHold(state)
		if h ~= nil and not h.ended then
			h.ended = true
			print(
				string.format(
					"[SHy-WISP] t=%.0f wisp glimmer-hold end why=%s secs=%.1f moves=%d attacks=%d atReturn=%s invisible=%s %s",
					now,
					why,
					now - h.at,
					h.moves,
					h.attacks,
					h.atReturn == nil and "-" or tostring(h.atReturn),
					tostring(bot:IsInvisible()),
					capeVerdict(state)
				)
			)
		end
		return false
	end
	if h == nil then
		h = { at = now, moves = 0, attacks = 0 }
		state.glimmerHoldLog = h
		print(
			string.format(
				"[SHy-WISP] t=%.0f wisp glimmer-hold start left=%.1f tethered=%s",
				now,
				state.returnAt - now,
				tostring(isTethered())
			)
		)
	end
	if h.atReturn == nil and now >= state.returnAt then
		h.atReturn = bot:IsInvisible()
	end
	state.glimmerHoldUntil = now + RelocateRules.GLIMMER_HOLD_STEP
	bot._castHoldUntil = math.max(bot._castHoldUntil or -1, state.glimmerHoldUntil)
	if attackOrderNow() then
		h.attacks = h.attacks + 1
	end
	local tethered = bot.stateTetheredHero
	local target
	if
		not state.breakTether
		and isTethered()
		and unitAlive(tethered)
		and GetUnitToUnitDistance(bot, tethered) > 250
	then
		target = tethered:GetLocation()
	elseif now >= state.returnAt then
		target = Fu.GetTeamFountain()
	else
		target = bot:GetLocation()
	end
	bot:Action_MoveToLocation(target)
	h.moves = h.moves + 1
	return true
end
-- Did Io live through the return? Set when the return is over (relocateTick), read every think; Io's own think may not
-- run while she is dead, so her deaths are counted. Line, RelocateRules.RETURN_WATCH s after the return:
-- [SHy-WISP] relocate-after died= glimmer= enemies= hp=.
local returnWatch = nil
local function watchReturn()
	local watch = returnWatch
	if watch == nil or DotaTime() < watch.at then
		return
	end
	returnWatch = nil
	print(
		string.format(
			"[SHy-WISP] t=%.0f wisp relocate-after died=%s glimmer=%s enemies=%d hp=%.2f",
			DotaTime(),
			tostring(GetHeroDeaths(bot:GetPlayerID()) > watch.deaths),
			tostring(watch.glimmer),
			watch.enemies,
			bot:IsAlive() and Fu.GetHP(bot) or 0
		)
	)
end
-- Follows one Relocate from the order to the return: the cast line once the cooldown shows it went off, the result
-- after the teleport, the keep / break decision before the return, and where both ended up. Returns true when it
-- issued an order this think.
local function relocateTick()
	local state = relocateState
	if state == nil then
		return false
	end
	local now = DotaTime()
	if not state.confirmed then
		if relocateAbility:GetCooldownTimeRemaining() > 0 then
			state.confirmed = true
			releaseOrderHold(state)
			state.teleportAt = now + state.delay
			state.resultAt = state.teleportAt + 1
			state.returnAt = state.teleportAt + RelocateRules.RETURN_TIME
			state.disabledDuring = disableDuringCast()
			state.origin = bot:GetLocation()
			-- Deaths counted from here: the hero think may not run while Io is dead, so "alive now" can't tell.
			state.ioDeaths = GetHeroDeaths(bot:GetPlayerID())
			if unitAlive(state.ally) then
				state.allyId = state.ally:GetPlayerID()
				state.allyDeaths = GetHeroDeaths(state.allyId)
			end
			-- The ally Io goes to (rescue / join): did it live until Io landed?
			if unitAlive(state.toUnit) then
				state.targetId = state.toUnit:GetPlayerID()
				state.targetDeaths = GetHeroDeaths(state.targetId)
			end
			print(
				string.format(
					"[SHy-WISP] t=%.0f wisp relocate-cast why=%s ally=%s hp=%.2f dps=%.0f ttd=%s delay=%.2f ours=%s enemies=%s partner=%s to=%s sends=%d waited=%.1f free=%.1f held=%.1f blocked=%s acts=%s actsHeld=%s ramp=%s enemiesNear=%s",
					now,
					state.why,
					state.allyName,
					state.hp,
					state.dps,
					state.ttd ~= nil and string.format("%.1f", state.ttd) or "-",
					state.delay,
					tostring(state.ours or "-"),
					tostring(state.enemies or "-"),
					state.allyName,
					state.toName or "fountain",
					state.sends or 0,
					now - state.orderAt,
					state.free or 0,
					state.held or 0,
					countText(state.blocked),
					countText(state.acts),
					countText(state.actsHeld),
					state.ramp or "-",
					tostring(state.enemiesNear or "-")
				)
			)
			if state.kind == "save" then
				bot._noTpUntil = state.returnAt
				if unitAlive(state.ally) then
					state.memory = {
						allyId = state.allyId,
						io = bot,
						teleportAt = state.teleportAt,
						returnAt = state.returnAt,
						released = false,
					}
					TeamMemory.Set(bot:GetTeam(), "wispRelocate", state.memory)
				end
			end
			return false
		end
		-- Not cast yet. The order is sent again every think (games 075-078: sent once, it was held by the difficulty
		-- layer's reaction delay, which needs the same order again within 0.6s, and never went out; a mode or item
		-- order in between can replace it too). gap= is the longest stretch without a think (no re-send possible).
		-- Only the thinks where Io could cast count toward ORDER_WAIT (free=); the others are counted by cause.
		local dt = now - (state.lastTickAt or now)
		state.maxGap = math.max(state.maxGap or 0, dt)
		state.lastTickAt = now
		local block = castBlock()
		if block == nil then
			state.free = (state.free or 0) + dt
		else
			state.blocked[block] = (state.blocked[block] or 0) + 1
		end
		local verdict = pendingVerdict(state, now)
		if verdict == "lost" then
			local okAction, action = pcall(function()
				return bot:GetCurrentActionType()
			end)
			print(
				string.format(
					"[SHy-WISP] t=%.0f wisp relocate-order-lost why=%s ally=%s sends=%d waited=%.1f free=%.1f gap=%.1f held=%.1f blocked=%s acts=%s actsHeld=%s castable=%s block=%s mode=%s action=%s",
					now,
					state.why,
					state.allyName,
					state.sends or 0,
					now - state.orderAt,
					state.free or 0,
					state.maxGap,
					state.held or 0,
					countText(state.blocked),
					countText(state.acts),
					countText(state.actsHeld),
					tostring(relocateAbility:IsFullyCastable()),
					block or "none",
					tostring(bot:GetActiveMode()),
					okAction and tostring(action) or "?"
				)
			)
			clearRelocate()
			return false
		end
		-- A save replaces an offensive order still waiting (logged as save-first) before its own drop reasons.
		if verdict ~= "disabled" and state.kind ~= "save" then
			local savePlan = considerRelocateSave()
			if savePlan ~= nil then
				issueRelocate(savePlan)
				return true
			end
		end
		if verdict ~= nil then
			logOrderDropped(state, verdict)
			clearRelocate()
			return false
		end
		if block == nil then
			-- Io's action before the re-send: 6 (BOT_ACTION_TYPE_USE_ABILITY) while our order still stands.
			local okAction, action = pcall(function()
				return bot:GetCurrentActionType()
			end)
			local actKey = okAction and tostring(action) or "?"
			local acts = (state.holdUntil ~= nil and now <= state.holdUntil) and state.actsHeld or state.acts
			acts[actKey] = (acts[actKey] or 0) + 1
			bot:Action_UseAbilityOnLocation(relocateAbility, state.target)
			state.sends = (state.sends or 0) + 1
			-- No TP order from the item think in the same frame (it would replace this one).
			bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 0.5)
			if RelocateRules.HoldWanted(state.free, state.held) then
				-- No mode or item order until the next re-send (the item think calls X.CastHoldTick meanwhile).
				if state.holdUntil ~= nil then
					state.held = state.held + math.min(dt, RelocateRules.ORDER_HOLD_STEP)
				end
				state.holdUntil = now + RelocateRules.ORDER_HOLD_STEP
				bot._castHoldUntil = state.holdUntil
			end
			return true
		end
		-- Not sent (a disable, or Io busy with an order of its own): a hold set by the last re-send runs out by itself.
		return false
	end
	if now < state.teleportAt then
		if state.disabledDuring == nil then
			state.disabledDuring = disableDuringCast()
		end
		-- The return goes back to where Io stood when it left.
		state.origin = bot:GetLocation()
		return false
	end
	if not state.resultDone then
		if now < state.resultAt then
			return false
		end
		state.resultDone = true
		local ioDied = GetHeroDeaths(bot:GetPlayerID()) > state.ioDeaths
		local allyDied = state.allyId ~= nil and GetHeroDeaths(state.allyId) > state.allyDeaths
		-- More than 2s late (Io was dead, no thinks): the positions say nothing about the teleport.
		local late = now - state.resultAt > 2
		local arrived = not ioDied and not late and GetUnitToLocationDistance(bot, state.target) < 1200
		local cancelled = not arrived and not ioDied and not late and bot:IsAlive()
		local allyAlive = not allyDied and unitAlive(state.ally)
		local allyThere = arrived and allyAlive and GetUnitToLocationDistance(state.ally, state.target) < 1200
		local died = "none"
		if ioDied and allyDied then
			died = "both"
		elseif ioDied then
			died = "io"
		elseif allyDied then
			died = "ally"
		end
		local modLeft = "-"
		pcall(function()
			local index = bot:GetModifierByName("modifier_wisp_relocate_return")
			if index ~= nil and index >= 0 then
				local remaining = bot:GetModifierRemainingDuration(index)
				if type(remaining) == "number" and remaining >= 0 then
					modLeft = string.format("%.1f", remaining)
				end
			end
		end)
		-- The rescued / joined ally (not the tethered partner): 1 when it died between the cast and now.
		local targetDied = "-"
		if state.targetId ~= nil then
			targetDied = GetHeroDeaths(state.targetId) > state.targetDeaths and "1" or "0"
		end
		print(
			string.format(
				"[SHy-WISP] t=%.0f wisp relocate-result why=%s ally=%s arrived=%s tether=%s died=%s late=%s cancelled=%s disabledDuring=%s ioReturn=%s returnLeft=%s allyReturn=%s originEnemies=%d target=%s targetDied=%s",
				now,
				state.why,
				state.allyName,
				tostring(arrived),
				tostring(allyThere and isTethered()),
				died,
				tostring(late),
				tostring(cancelled),
				state.disabledDuring or "-",
				tostring(bot:HasModifier("modifier_wisp_relocate_return")),
				modLeft,
				tostring(allyAlive and state.ally:HasModifier("modifier_wisp_relocate_return")),
				heroesNear(UnitType.EnemyHeroes, state.origin, 1500),
				state.toName or "-",
				targetDied
			)
		)
		if not arrived then
			bot._noTpUntil = nil
			clearRelocate()
			return false
		end
		if not allyThere then
			state.ally = nil
			if state.memory ~= nil then
				state.memory.released = true
			end
		end
		return false
	end
	local left, leftSource = returnLeft(state, now)
	-- Glimmer Cape first, then the tether decision and its break; a Cape not cast by then is tried again after them.
	if left > RelocateRules.RETURN_DECIDE and glimmerBeforeReturn(state, now, left) then
		return true
	end
	if not state.decided then
		if state.kind == "self" or state.ally == nil then
			state.decided = true
		elseif left <= RelocateRules.RETURN_DECIDE then
			state.decided = true
			local allyAlive = unitAlive(state.ally)
			local enemiesAtOrigin, visible, seen = enemiesAtReturn(state, now)
			local alliesAtOrigin = heroesNear(UnitType.AlliedHeroes, state.origin, 1500, bot, state.ally)
			local offense = state.kind == "join" or state.kind == "rescue"
			local chase = offense and allyAlive and chaseRead(state.ally) or {}
			-- The tether to this ally, not just any: game 255 t=2371-2376, the one to Techies broke on range, she
			-- tethered Magnus, and the return read "keep why=hurt" for Techies at 9% HP, who stayed in the enemy base.
			local decision, why = RelocateRules.ReturnDecision({
				allyAlive = allyAlive,
				tetherUp = isTethered() and bot.stateTetheredHero == state.ally,
				allyHp = allyAlive and Fu.GetHP(state.ally) or 0,
				alliesAtOrigin = alliesAtOrigin,
				enemiesAtOrigin = enemiesAtOrigin,
				offense = offense,
				chasing = chase.chasing,
				alliesThere = chase.alliesThere,
				enemiesThere = chase.enemiesThere,
				preyHp = chase.preyHp,
			})
			print(
				string.format(
					"[SHy-WISP] t=%.0f wisp relocate-return %s why=%s ally=%s hp=%.2f left=%.1f src=%s ours=%d enemies=%d visible=%d seen=%d kind=%s chase=%s there=%dv%d prey=%.2f",
					now,
					decision,
					why,
					state.allyName,
					allyAlive and Fu.GetHP(state.ally) or 0,
					left,
					leftSource,
					alliesAtOrigin + 2,
					enemiesAtOrigin,
					visible,
					seen,
					tostring(state.kind),
					tostring(chase.chasing or false),
					(chase.alliesThere or 0) + 1,
					chase.enemiesThere or 0,
					chase.preyHp or -1
				)
			)
			if decision == "break" then
				state.breakTether = true
				if state.memory ~= nil then
					state.memory.released = true
				end
			end
		end
	end
	-- Break the tether so the ally stays home; Io itself cannot cancel its return (no such ability in the game file).
	if state.breakTether and isTethered() and left > 0.1 then
		if tetherBreakAbility ~= nil and not tetherBreakAbility:IsHidden() and tetherBreakAbility:IsFullyCastable() then
			bot:Action_UseAbility(tetherBreakAbility)
			bot._wispTetherBreakAt = DotaTime()
			return true
		end
	end
	if left <= RelocateRules.RETURN_DECIDE and glimmerBeforeReturn(state, now, left) then
		return true
	end
	-- Hidden by the Cape: move orders only until the line below reads the invisibility (game 256).
	if glimmerHold(state, now) then
		return true
	end
	if now >= state.returnAt + RelocateRules.GLIMMER_HOLD_AFTER then
		print(
			string.format(
				"[SHy-WISP] t=%.0f wisp relocate-back ally=%s ioFountain=%d allyFountain=%d glimmer=%s invisible=%s %s",
				now,
				state.allyName,
				Fu.GetDistanceFromAllyFountain(bot),
				unitAlive(state.ally) and Fu.GetDistanceFromAllyFountain(state.ally) or -1,
				tostring(state.glimmerCast == true),
				tostring(bot:IsInvisible()),
				capeVerdict(state)
			)
		)
		returnWatch = {
			at = state.returnAt + RelocateRules.RETURN_WATCH,
			deaths = state.ioDeaths,
			glimmer = state.glimmerCast == true,
			enemies = state.glimmerEnemies or 0,
		}
		clearRelocate()
	end
	return false
end
-- An error in the tick would repeat every think with the state stuck (and Tether blocked): log it once, drop the state.
local function guardedRelocateTick()
	local ok, result = pcall(relocateTick)
	if ok then
		return result
	end
	pcall(print, string.format("[SHy-WISP] t=%.0f wisp relocate-error %s", DotaTime(), tostring(result)))
	clearRelocate()
	return false
end
-- Between the teleport and the return Io stays with the relocated ally so the tether holds.
local function relocateHolding()
	local state = relocateState
	return state ~= nil
		and state.confirmed
		and state.ally ~= nil
		and not state.breakTether
		and DotaTime() < (state.returnAt or 0)
end
-- Io's own support trip (#47, live note 2026-12-24: "she did not pull creeps when lane pushed too much, or take
-- lotus"): a pull (lane_pull.lua, run by the laning mode), a stack or a ward walk (the ward mode), a lotus walk (the
-- lotus pool mode, or the rune mode's objective walk) or a rune (the rune mode); nil when none.
local tripModules = nil
local function supportTask()
	if tripModules == nil then
		local okPull, LanePull = pcall(require, GetScriptDirectory() .. "/lib/systems/lane_pull")
		local okStack, Stack = pcall(require, GetScriptDirectory() .. "/lib/systems/stack")
		tripModules = { pull = okPull and LanePull or nil, stack = okStack and Stack or nil }
	end
	if tripModules.pull ~= nil and tripModules.pull.IsActive(bot) then
		return "pull"
	end
	local mode = bot:GetActiveMode()
	if mode == BotMode.Ward then
		return tripModules.stack ~= nil and tripModules.stack.IsActive(bot) and "stack" or "ward"
	end
	if mode == BotMode.Rune then
		return bot._mapObjKind == "lotus" and "lotus" or "rune"
	end
	if BOT_MODE_LOTUS_POOL ~= nil and mode == BOT_MODE_LOTUS_POOL then
		return "lotus"
	end
	return nil
end
-- Break the tether (wisp_tether_break: no target, cast point 0, cooldown 1) and print line, once per second at most
-- (an order that did not go through is given again on the next think). Returns true when ordered.
local function breakTether(line)
	if tetherBreakAbility == nil or tetherBreakAbility:IsHidden() or not tetherBreakAbility:IsFullyCastable() then
		return false
	end
	local now = DotaTime()
	if now - (bot._wispTetherBreakAt or -999) >= 1 then
		pcall(print, string.format("[SHy-WISP] t=%.0f wisp %s", now, line))
	end
	bot:Action_UseAbility(tetherBreakAbility)
	bot._wispTetherBreakAt = now
	return true
end
-- The escape Tether (#47, game 251; the rules: TetherRules.Chased, EscapePick, EscapeStep). One at a time, from its
-- order to the moment it is let go: { unit, kind ("hero" | "creep"), name, at, x, y, near, hp, speed (at the order),
-- up, landed, disabled }.
local escape = nil
-- The outcome line 6 s after an escape: { at, hp, kind, deaths }. The death count tells it: this file does not run while
-- she is dead, so the line can come after the respawn.
local escapeCheck = nil
-- Whether the game lets her tether a creep is not known (AbilityUnitTargetType CUSTOM in the game file): the first cast
-- on one that brings no tether, while she could act, ends the tries on creeps for the game.
local creepRefused = false
local function unitThere(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end
-- Allied heroes and lane creeps in cast range: the positions for the rule and the units behind them.
local function escapeTargets()
	local spots, units = {}, {}
	local function add(unit, hero)
		local loc = unit:GetLocation()
		spots[#spots + 1] = { x = loc.x, y = loc.y, hero = hero }
		units[#units + 1] = unit
	end
	for _, allyHero in ipairs(bot:GetNearbyHeroes(TetherRules.CAST_RANGE, false, BotMode.None) or {}) do
		if allyHero ~= bot and IsValidHero(allyHero) and not allyHero:IsIllusion() then
			add(allyHero, true)
		end
	end
	if not creepRefused then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(TetherRules.CAST_RANGE, false) or {}) do
			if unitThere(creep) then
				add(creep, false)
			end
		end
	end
	return spots, units
end
-- Chased and Tether can go out: pull herself to an ally or creep on her way home, breaking the current tether first.
-- Returns true when it gave an order.
local function considerEscapeTether()
	if escape ~= nil or relocateState ~= nil or not tetherAbility:IsTrained() then
		return false
	end
	local step = TetherRules.EscapeStep({
		tethered = isTethered(),
		breakReady = tetherBreakAbility ~= nil
			and not tetherBreakAbility:IsHidden()
			and tetherBreakAbility:IsFullyCastable(),
		cooldown = tetherAbility:GetCooldownTimeRemaining(),
		mana = bot:GetMana(),
		cost = tetherAbility:GetManaCost(),
	})
	if step == nil or step == "cast" and not tetherAbility:IsFullyCastable() then
		return false
	end
	local spots, units = escapeTargets()
	local me, home = bot:GetLocation(), Fu.GetTeamFountain()
	local pick, spot = TetherRules.EscapePick({ x = me.x, y = me.y }, spots, enemySpots(), { x = home.x, y = home.y })
	if pick == nil then
		logTether("escape-none", string.format("escape-skip why=no-target units=%d hp=%.2f", #units, Fu.GetHP(bot)))
		return false
	end
	local unit = units[pick]
	local text = string.format(
		"to=%s kind=%s dist=%d near=%d nearThere=%d home=%d hp=%.2f",
		shortName(unit),
		spots[pick].hero and "hero" or "creep",
		GetUnitToUnitDistance(bot, unit),
		spot.was,
		spot.near,
		spot.home,
		Fu.GetHP(bot)
	)
	if step == "break" then
		local ally = bot.stateTetheredHero
		if breakTether(string.format("escape-break from=%s %s", ally ~= nil and shortName(ally) or "-", text)) then
			bot.stateTetheredHero = nil
			return true
		end
		return false
	end
	pcall(
		print,
		string.format("[SHy-WISP] t=%.0f wisp escape-tether %s rooted=%s", DotaTime(), text, tostring(bot:IsRooted()))
	)
	escape = {
		unit = unit,
		kind = spots[pick].hero and "hero" or "creep",
		name = shortName(unit),
		at = DotaTime(),
		x = me.x,
		y = me.y,
		near = spot.was,
		hp = Fu.GetHP(bot),
		speed = bot:GetCurrentMovementSpeed(),
		deaths = GetHeroDeaths(bot:GetPlayerID()),
	}
	orderTether(unit, "escape", true)
	return true
end
-- Follows the escape Tether: did the game take it, where the pull put her, and when it is let go. Every think, before
-- the early returns. Returns true when it ordered the break.
local function escapeTick()
	local now = DotaTime()
	if escapeCheck ~= nil and now - escapeCheck.at >= 6 then
		local died = GetHeroDeaths(bot:GetPlayerID()) > escapeCheck.deaths
		pcall(
			print,
			string.format(
				"[SHy-WISP] t=%.0f wisp escape-after kind=%s alive=%s hp0=%.2f hp=%.2f",
				now,
				escapeCheck.kind,
				died and "no" or "yes",
				escapeCheck.hp,
				died and 0 or Fu.GetHP(bot)
			)
		)
		escapeCheck = nil
	end
	local e = escape
	if e == nil then
		return false
	end
	if not bot:IsAlive() then
		escape = nil
		return false
	end
	local tethered = isTethered()
	e.up = e.up or tethered
	e.disabled = e.disabled or bot:IsStunned() or bot:IsSilenced() or bot:IsHexed()
	if not e.landed then
		local dist = unitThere(e.unit) and GetUnitToUnitDistance(bot, e.unit) or 0
		if not e.up and now - e.at < ORDER_GRACE then
			return false
		end
		if e.up and tethered and dist > TetherRules.LATCH_STOP + 100 and now - e.at < 2 then
			return false
		end
		e.landed = true
		local me = bot:GetLocation()
		local near = TetherRules.NearestTo(me.x, me.y, enemySpots())
		pcall(
			print,
			string.format(
				"[SHy-WISP] t=%.0f wisp escape-result took=%s to=%s kind=%s secs=%.1f moved=%d near0=%d near=%d "
					.. "speed0=%d speed=%d disabled=%s",
				now,
				e.up and "yes" or "no",
				e.name,
				e.kind,
				now - e.at,
				math.sqrt((me.x - e.x) ^ 2 + (me.y - e.y) ^ 2),
				e.near,
				near or -1,
				e.speed,
				bot:GetCurrentMovementSpeed(),
				e.disabled and "yes" or "no"
			)
		)
		if not e.up then
			creepRefused = creepRefused or e.kind == "creep" and not e.disabled
			escape = nil
			return false
		end
		escapeCheck = { at = e.at, hp = e.hp, kind = e.kind, deaths = e.deaths }
	end
	if not tethered then
		escape = nil
		return false
	end
	local running = Fu.IsRetreating(bot)
	local release = TetherRules.EscapeRelease({
		hero = e.kind == "hero",
		speed = bot:GetCurrentMovementSpeed(),
		speedBefore = e.speed,
		running = running,
	})
	if release ~= nil then
		if breakTether(string.format("escape-release why=%s to=%s kind=%s", release, e.name, e.kind)) then
			escape = nil
			return true
		end
		return false
	end
	-- She no longer runs: an allied hero becomes her tethered ally, and the usual rules follow or release him.
	if not running and IsValidHero(e.unit) then
		bot.stateTetheredHero = e.unit
		escape = nil
	end
	return false
end
-- In the laning stage a tether no reason keeps (TetherRules.KeepReason) is let go after TetherRules.IDLE_RELEASE s
-- (live note 2026-12-24: the t=102 tether on Bloodseeker stayed up through 12:00). Not during a Relocate or a rescue
-- (their tether is their own). Checked every 0.5s. Returns true when it ordered the break.
local function considerTetherKeep()
	local ally = bot.stateTetheredHero
	if
		not isTethered()
		or not IsValidHero(ally)
		or relocateState ~= nil
		or offenseState ~= nil
		or not Fu.IsInLaningPhase()
	then
		bot._wispTetherIdleAt = nil
		bot._wispKeepWhy = nil
		return false
	end
	local now = DotaTime()
	if now < (bot._wispKeepCheckAt or -999) then
		return false
	end
	bot._wispKeepCheckAt = now + 0.5
	local keep = TetherRules.KeepReason(tetherFacts(ally, ioLowNow(), true))
	-- The last keep reason, for the tether-end line (keep=; none: the idle clock ran).
	bot._wispKeepWhy = keep or "none"
	if keep ~= nil then
		bot._wispTetherIdleAt = nil
		return false
	end
	bot._wispTetherIdleAt = bot._wispTetherIdleAt or now
	local release, idle = TetherRules.IdleRelease(bot._wispTetherIdleAt, now)
	if not release then
		return false
	end
	bot._wispTetherIdleAt = nil
	return breakTether(
		string.format(
			"tether-release why=idle ally=%s idle=%.0f hp=%.2f dist=%d",
			shortName(ally),
			idle,
			Fu.GetHP(ally),
			GetUnitToUnitDistance(bot, ally)
		)
	)
end
-- One line when a tether ends (#47): how it ended (TetherRules.EndWhy), how long it was up, the last distance seen and
-- how many attacks Io released while it was up (hits, counted from GetLastAttackTime changes), and in the laning stage
-- the last reason that kept it (keep=, considerTetherKeep; "-" outside it). It shows whether a tethered Io attacks, how
-- often a tether breaks by range, and why a long lane tether was held. Every think, before the early returns.
-- Its first frame prints tether-up with the reason of the order: one line per cast that took. The watch runs on Io's
-- own modifier: an ally that is invulnerable for a moment (Phantom Lancer's Doppelganger) used to end it and start a
-- new one, so the end lines counted up to a third too many tethers (game 251).
local tetherWatch = nil
local function watchTether()
	local now = DotaTime()
	if bot:IsAlive() and isTethered() then
		local ally = escape ~= nil and escape.unit or bot.stateTetheredHero
		local last = bot:GetLastAttackTime()
		if unitThere(ally) and (tetherWatch == nil or tetherWatch.ally ~= ally) then
			tetherWatch = { ally = ally, name = shortName(ally), since = now, hits = 0, last = last }
			tetherWatch.dist = GetUnitToUnitDistance(bot, ally)
			pcall(
				print,
				string.format(
					"[SHy-WISP] t=%.0f wisp tether-up why=%s ally=%s dist=%d mp=%.2f lane=%s",
					now,
					tetherOrder.unit == ally and tetherOrder.why or "-",
					tetherWatch.name,
					tetherWatch.dist,
					Fu.GetMP(bot),
					Fu.IsInLaningPhase() and "yes" or "no"
				)
			)
		elseif tetherWatch ~= nil and last ~= tetherWatch.last then
			tetherWatch.hits = tetherWatch.hits + 1
			tetherWatch.last = last
		end
		if tetherWatch ~= nil then
			if IsValidHero(tetherWatch.ally) then
				tetherWatch.dist = GetUnitToUnitDistance(bot, tetherWatch.ally)
			end
			tetherWatch.seenAt = now
			return
		end
	end
	local watch = tetherWatch
	if watch == nil then
		return
	end
	tetherWatch = nil
	local allyAlive = watch.ally ~= nil and not watch.ally:IsNull() and watch.ally:IsAlive()
	local why = TetherRules.EndWhy({
		own = now - (bot._wispTetherBreakAt or -999) < 1.5,
		unseen = now - (watch.seenAt or now) > 1,
		ioAlive = bot:IsAlive(),
		allyAlive = allyAlive,
		dist = watch.dist,
	})
	pcall(
		print,
		string.format(
			"[SHy-WISP] t=%.0f wisp tether-end why=%s ally=%s secs=%.0f dist=%d hits=%d keep=%s",
			now,
			why,
			watch.name,
			now - watch.since,
			watch.dist or -1,
			watch.hits,
			bot._wispKeepWhy or "-"
		)
	)
end
-- What Io's mana went into in lane, one line a minute (#47, game 251): the casts of each spell, counted when its
-- cooldown starts, their mana, the lowest mana share of the minute and why the last Spirits went out or not
-- (WispManaRules).
local laneMana = nil
local function watchLaneMana()
	local now = DotaTime()
	if now < 0 or not Fu.IsInLaningPhase() then
		laneMana = nil
		return
	end
	local minute = math.floor(now / 60)
	if laneMana ~= nil and laneMana.minute ~= minute then
		pcall(
			print,
			string.format(
				"[SHy-WISP] t=%.0f wisp lane-mana min=%d tether=%d spirits=%d overcharge=%d spent=%d mp=%.2f mpLow=%.2f "
					.. "spiritsWhy=%s",
				now,
				laneMana.minute,
				laneMana.casts[1],
				laneMana.casts[2],
				laneMana.casts[3],
				laneMana.spent,
				Fu.GetMP(bot),
				laneMana.low,
				bot._wispSpiritsWhy or "-"
			)
		)
		laneMana = { minute = minute, casts = { 0, 0, 0 }, spent = 0, low = 1, cooldowns = laneMana.cooldowns }
	end
	laneMana = laneMana or { minute = minute, casts = { 0, 0, 0 }, spent = 0, low = 1, cooldowns = {} }
	laneMana.low = math.min(laneMana.low, bot:IsAlive() and Fu.GetMP(bot) or 1)
	for index, ability in ipairs({ tetherAbility, spiritsAbility, overchargeAbility }) do
		local left = ability:GetCooldownTimeRemaining()
		if left > (laneMana.cooldowns[index] or left) + 1 then
			laneMana.casts[index] = laneMana.casts[index] + 1
			laneMana.spent = laneMana.spent + ability:GetManaCost()
		end
		laneMana.cooldowns[index] = left
	end
end
-- Io's attack target when Io is attacking an enemy unit (hero, creep or building) in reach now, or released an attack
-- in the last second; else nil. Io's attack range is AttackRange 500 in the game file (bot:GetAttackRange() reads it
-- with items).
local function attackingTarget()
	local target = bot:GetAttackTarget()
	if target == nil or target:IsNull() or not target:IsAlive() or target:GetTeam() == bot:GetTeam() then
		return nil
	end
	local reach = bot:GetAttackRange() + bot:GetBoundingRadius() + target:GetBoundingRadius()
	if GetUnitToUnitDistance(bot, target) <= reach or GameTime() - bot:GetLastAttackTime() < 1 then
		return target
	end
	return nil
end
-- The follow and follow-skip lines: each at most once per 5s.
local followLogAt = { follow = -999, skip = -999 }
local function logFollow(kind, line)
	local now = DotaTime()
	if now < followLogAt[kind] then
		return
	end
	followLogAt[kind] = now + 5
	pcall(print, string.format("[SHy-WISP] t=%.0f wisp %s", now, line))
end
-- Follow the tethered ally only before the tether is at risk (TetherRules.FollowDecision; #47, live note 2026-12-24:
-- "Io never attacking enemy or creeps in range when tethering"). The old step moved Io to the ally on every think past
-- 650, which cancelled each attack the mode gave, and Io hovered at 650-663. Now, inside the limit (800, or the old
-- 650 while a Relocate is under way), the follow gives no order and the mode's attack runs.
-- task / fight: Io's support trip (supportTask) and whether a fight with heroes is on; on a trip with no fight Io is
-- not walked back, and it breaks the tether once it would break anyway (TetherRules.TASK_RELEASE_AT).
local function followTether(ally, task, fight)
	local dist = GetUnitToUnitDistance(bot, ally)
	local soon = GetUnitToLocationDistance(bot, ally:GetExtrapolatedLocation(TetherRules.LOOKAHEAD))
	local action, why, limit = TetherRules.FollowDecision({
		dist = dist,
		soon = soon,
		relocating = relocateState ~= nil,
		task = task,
		fight = fight,
	})
	if action == "release" then
		breakTether(
			string.format(
				"tether-release why=%s ally=%s dist=%d soon=%d limit=%d",
				why,
				shortName(ally),
				dist,
				soon,
				limit
			)
		)
		return
	end
	if why == "task" and dist > TetherRules.OLD_FOLLOW_AT then
		logFollow("skip", string.format("follow-skip why=task task=%s ally=%s dist=%d", task, shortName(ally), dist))
		return
	end
	if action == "follow" then
		logFollow(
			"follow",
			string.format(
				"follow-tether why=%s ally=%s dist=%d soon=%d limit=%d",
				why,
				shortName(ally),
				dist,
				soon,
				limit
			)
		)
		bot:Action_MoveToLocation(ally:GetLocation())
		return
	end
	-- What the old step would have walked away from: an attack past 650, or the latch / a dropping tether past the
	-- radius.
	if why == "beyond" then
		logFollow("skip", string.format("follow-skip why=beyond ally=%s dist=%d", shortName(ally), dist))
	elseif dist > TetherRules.OLD_FOLLOW_AT then
		local target = attackingTarget()
		if target ~= nil then
			logFollow(
				"skip",
				string.format(
					"follow-skip why=attack target=%s ally=%s dist=%d soon=%d limit=%d",
					shortName(target),
					shortName(ally),
					dist,
					soon,
					limit
				)
			)
		end
	end
end
local function skillsComplement()
	-- Before the early returns: the damage rate needs samples while Io is stunned too, and the Relocate result is due
	-- whatever Io is doing.
	sampleHp()
	watchTether()
	watchLaneMana()
	watchReturn()
	local ordered = guardedRelocateTick()
	local released = escapeTick()
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() or ordered or released then
		return
	end
	nearbyEnemies = bot:GetNearbyHeroes(1600, true, BotMode.None) or {}
	-- A core in danger goes before a support on the tether, also before that support's save.
	if relocateState == nil and considerTetherSwitch(true) then
		return
	end
	-- The save goes first: a danger think used to cast Spirits or Overcharge instead (#47). Only a Relocate for Io
	-- herself waits for the escape Tether: that one works at once, Relocate takes 3 to 3.5 s and can follow from the
	-- new spot.
	local savePlan = considerRelocateSave()
	local saveOther = savePlan ~= nil and string.sub(savePlan.why, 1, 5) ~= "self-"
	if not saveOther and chasedNow() and considerEscapeTether() then
		return
	end
	if savePlan ~= nil then
		issueRelocate(savePlan)
		return
	end
	if relocateState == nil then
		local rescueStep, rescueTarget = considerOffense()
		if rescueStep == "tether" then
			orderTether(rescueTarget, "rescue")
			return
		elseif rescueStep == "relocate" then
			issueRelocate(rescueTarget)
			return
		end
	end
	-- No new tether while the ally is being let go before the return (it would bring the ally back after all).
	local releasing = relocateState ~= nil and relocateState.breakTether
	local tetherDesire, tetherTarget, tetherWhy = BotActionDesire.None, nil, nil
	-- Io's own support trip (a pull, stack, ward walk, lotus walk or rune) with no fight on: no tether switch, a new
	-- tether only for an ally in trouble, and the follow step lets the trip run (#47, live note 2026-12-24). A fight:
	-- Io in a hero fight, or the tethered ally hurt and in one (TetherRules.AllyInTrouble; one harass hit on a healthy
	-- lane core is not one).
	local tethered = bot.stateTetheredHero
	local task = supportTask()
	local fight = false
	if task ~= nil then
		fight = heroFight(bot)
			or (isTethered() and IsValidHero(tethered) and TetherRules.AllyInTrouble(
				Fu.GetHP(tethered),
				heroFight(tethered)
			))
			or false
	end
	local trip = not fight and task or nil
	if relocateState == nil and trip == nil and considerTetherSwitch() then
		return
	end
	if considerTetherKeep() then
		return
	end
	if not releasing then
		tetherDesire, tetherTarget, tetherWhy = considerTether(trip)
	end
	if tetherDesire > 0 and tetherTarget then
		orderTether(tetherTarget, tetherWhy)
		return
	end
	local overchargeDesire = considerOvercharge()
	if overchargeDesire > 0 then
		bot:Action_UseAbility(overchargeAbility)
		return
	end
	local spiritsDesire = considerSpirits()
	if spiritsDesire > 0 then
		bot:Action_UseAbility(spiritsAbility)
		return
	end
	local relocatePlan = considerRelocate()
	if relocatePlan ~= nil then
		issueRelocate(relocatePlan)
		return
	end
	-- Follow the tethered ally: the tether breaks past 1000 range (MAX TETHER DISTANCE in the game file) and nothing
	-- else kept Io near the ally, so modes walked Io away and broke it; followTether walks Io back only before that.
	-- While a Relocate is under way (the delay, then the fountain until the return) Io follows even when retreating,
	-- so the tether holds.
	local tetheredHero = bot.stateTetheredHero
	if isTethered() and IsValidHero(tetheredHero) and (not Fu.IsRetreating(bot) or relocateHolding()) then
		followTether(tetheredHero, task, fight)
	end
end
local function minionThink(minion)
	if Minion.IsValidUnit(minion) then
		Minion.IllusionThink(minion)
	end
end
local X = buildHeroExport(heroConfig, skillsComplement, minionThink)
-- While a Relocate order is held against other orders (RelocateRules.ORDER_HOLD_AFTER) the item think runs this
-- instead of SkillsComplement: the HP samples and the re-send go on.
function X.CastHoldTick()
	sampleHp()
	watchTether()
	guardedRelocateTick()
end
return X
