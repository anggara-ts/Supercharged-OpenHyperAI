-- Shared helper: hero state.
local function installHeroState(Fu)
	-- #404: Frostbite blocks our attack only on a non-ancient creep (bots/lib/systems/frostbite_rules.lua).
	local FrostbiteRules = require(GetScriptDirectory() .. "/lib/systems/frostbite_rules")
	-- #348: a leash (Dream Coil, Pounce, Dead in the Water) blocks the same casts as a root
	-- (bots/lib/systems/leash_rules.lua).
	local LeashRules = require(GetScriptDirectory() .. "/lib/systems/leash_rules")
	-- The leash the unit is under ("coil", "pounce", "anchor"), or nil. Modifier reads once per frame per unit, and
	-- none in a game without Puck, Slark or Tidehunter.
	function Fu.LeashWhy(unit)
		if unit == nil or unit:IsNull() then
			return nil
		end
		return LeashRules.Why(unit)
	end
	-- Why a leap, blink or TP (a DOTA_ABILITY_BEHAVIOR_ROOT_DISABLES spell or item) can't be cast now: "rooted", a
	-- leash (Fu.LeashWhy), or nil. IsRooted() misses a leash (live game 3f2b3ab: Techies under Dream Coil read root=no
	-- while the engine refused his Blast Off "while rooted").
	function Fu.RootedOrLeashedWhy(unit)
		if unit == nil or unit:IsNull() then
			return nil
		end
		return LeashRules.BlockedWhy(unit:IsRooted(), LeashRules.Why(unit))
	end
	function Fu.IsRootedOrLeashed(unit)
		return Fu.RootedOrLeashedWhy(unit) ~= nil
	end
	-- [SHy-LEASH] skip spell= why=: a hero file did not order spell (its name) because of why. At most once per 3 s per
	-- bot and spell.
	function Fu.LogLeashSkip(unit, spell, why)
		if unit == nil or why == nil then
			return
		end
		pcall(LeashRules.Log, unit, "skip", spell, why)
	end
	function Fu.HasQueuedAction(bot)
		if bot ~= GetBot() then
			return false
		end
		return bot:NumQueuedActions() > 0
	end
	function Fu.IsTryingtoUseAbility(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return unit:IsCastingAbility() or unit:IsUsingAbility() or unit:IsChanneling()
	end
	function Fu.CanNotUseAction(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return not unit:IsAlive()
			or Fu.HasQueuedAction(unit)
			or unit:IsInvulnerable() and not unit:HasModifier("modifier_fountain_invulnerability") and not unit:HasModifier(
				"modifier_dazzle_nothl_projection_soul_debuff"
			)
			or unit:IsCastingAbility()
			or unit:IsUsingAbility()
			or unit:IsChanneling()
			or unit:IsStunned() and not unit:HasModifier("modifier_dazzle_nothl_projection_soul_debuff")
			or unit:IsNightmared()
			or unit:HasModifier("modifier_ringmaster_the_box_buff")
			or unit:HasModifier("modifier_item_forcestaff_active")
			or unit:HasModifier("modifier_phantom_lancer_phantom_edge_boost")
			or unit:HasModifier("modifier_tinker_rearm")
	end
	function Fu.CanNotUseAbility(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return not unit:IsAlive()
			or Fu.HasQueuedAction(unit)
			or unit:IsInvulnerable() and not unit:HasModifier("modifier_fountain_invulnerability") and not unit:HasModifier(
				"modifier_dazzle_nothl_projection_soul_debuff"
			)
			or unit:IsCastingAbility()
			or unit:IsUsingAbility()
			or unit:IsChanneling()
			or unit:IsSilenced()
			or unit:IsStunned() and not unit:HasModifier("modifier_dazzle_nothl_projection_soul_debuff")
			or unit:IsHexed()
			or unit:IsNightmared()
			or unit:HasModifier("modifier_ringmaster_the_box_buff")
			or unit:HasModifier("modifier_doom_bringer_doom")
			or unit:HasModifier("modifier_item_forcestaff_active")
	end
	local damageOverTimeModifiers = {
		"modifier_viper_corrosive_skin_slow",
		"modifier_viper_poison_attack_slow",
		"modifier_venomancer_poison_sting_debuff",
		"modifier_venomancer_venomous_gale",
		"modifier_huskar_burning_spear_debuff",
		"modifier_doom_bringer_scorched_earth_effect_enemy",
		"modifier_jakiro_liquid_fire_burn",
		"modifier_pudge_rot",
		"modifier_queenofpain_shadow_strike",
		"modifier_ancient_apparition_ice_blast",
		"modifier_item_radiance_debuff",
		"modifier_item_urn_damage",
		"modifier_item_spirit_vessel_damage",
		"modifier_ogre_magi_ignite",
		"modifier_batrider_napalm",
	}
	function Fu.HasDamageOverTimeDebuff(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		for _, modifierName in pairs(damageOverTimeModifiers) do
			if unit:HasModifier(modifierName) then
				return true
			end
		end
		return false
	end
	local towerAggroCooldowns = {}
	local denyCooldowns = {}
	local function IsOnCooldown(cooldowns, bot, duration)
		local playerId = bot:GetPlayerID()
		if cooldowns[playerId] and DotaTime() < cooldowns[playerId] then
			return true
		end
		return false
	end
	local function StartCooldown(cooldowns, bot, duration)
		cooldowns[bot:GetPlayerID()] = DotaTime() + duration
	end
	function Fu.TryDropTowerAggro(bot)
		if IsOnCooldown(towerAggroCooldowns, bot, 0) then
			return false
		end
		local nearbyTowers = bot:GetNearbyTowers(900, true)
		if nearbyTowers == nil or #nearbyTowers == 0 then
			return false
		end
		for _, tower in pairs(nearbyTowers) do
			if Fu.IsValidBuilding(tower) and tower:GetAttackTarget() == bot then
				-- Only a creep already in attack range: walking up to one kept the hero under the
				-- tower longer. (It also right-clicked allied heroes; gone.)
				local nearbyAllyCreeps = bot:GetNearbyLaneCreeps(bot:GetAttackRange() + 250, false)
				for _, creep in pairs(nearbyAllyCreeps) do
					if
						Fu.IsValid(creep)
						and GetUnitToUnitDistance(creep, tower) <= (tower:GetAttackRange() or 700)
						and GetUnitToUnitDistance(bot, creep) <= bot:GetAttackRange() + 50
					then
						bot:Action_AttackUnit(creep, true)
						StartCooldown(towerAggroCooldowns, bot, 1.5)
						return true
					end
				end
				local retreatLocation = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 500)
				bot:Action_MoveToLocation(retreatLocation)
				StartCooldown(towerAggroCooldowns, bot, 1.5)
				return true
			end
		end
		return false
	end
	-- Push mode's tower deny goes through the every-mode rule (#521, bots/lib/systems/tower_deny.lua: any tier, the
	-- enemy at the tower or a tier 1 below 5%, [SHy-DENY]). Loaded on first use (it requires func_utils itself).
	local TowerDeny = nil
	function Fu.TryDenyTower(bot)
		if TowerDeny == nil then
			local ok, module = pcall(require, GetScriptDirectory() .. "/lib/systems/tower_deny")
			TowerDeny = ok and module or false
		end
		return TowerDeny ~= false and TowerDeny.Tick(bot)
	end
	function Fu.TryDenyAllyHero(bot)
		if IsOnCooldown(denyCooldowns, bot, 0) then
			return false
		end
		local nearbyAllies = bot:GetNearbyHeroes(700, false, BOT_MODE_NONE)
		if nearbyAllies == nil then
			return false
		end
		for _, ally in pairs(nearbyAllies) do
			if
				Fu.IsValidHero(ally)
				and ally ~= bot
				and Fu.CanBeAttacked(ally)
				and Fu.GetHP(ally) < 0.05
				and (
					ally:HasModifier("modifier_doom_bringer_doom")
					or ally:HasModifier("modifier_queenofpain_shadow_strike")
					or ally:HasModifier("modifier_venomancer_venomous_gale")
					or ally:HasModifier("modifier_venomancer_poison_sting_debuff")
				)
			then
				bot:Action_AttackUnit(ally, false)
				StartCooldown(denyCooldowns, bot, 2.0)
				return true
			end
		end
		return false
	end
	local undyingModifiers = {
		"modifier_abaddon_borrowed_time",
		"modifier_dazzle_shallow_grave",
		"modifier_wind_waker",
		"modifier_item_wind_waker",
		"modifier_oracle_false_promise_timer",
		"modifier_item_aeon_disk_buff",
	}
	local modifierTime = 0
	function Fu.HasMovableUndyingModifier(unit, minDuration)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		for _, modifierName in pairs(undyingModifiers) do
			if unit:HasModifier(modifierName) then
				modifierTime = Fu.GetModifierTime(unit, modifierName)
				if modifierTime > 0 then
					if modifierTime > minDuration then
						return true
					end
					return false
				end
			end
		end
		return false
	end
	function Fu.IsWithoutTarget(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return unit:CanBeSeen()
			and unit:GetAttackTarget() == nil
			and (unit:GetTeam() == GetBot():GetTeam() and unit:GetTarget() == nil)
	end
	function Fu.IsUnderLongDurationStun(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return unit:HasModifier("modifier_bane_fiends_grip")
			or unit:HasModifier("modifier_legion_commander_duel")
			or unit:HasModifier("modifier_enigma_black_hole_pull")
			or unit:HasModifier("modifier_faceless_void_chronosphere_freeze")
			or unit:HasModifier("modifier_magnataur_reverse_polarity")
			or unit:HasModifier("modifier_tidehunter_ravage")
			or unit:HasModifier("modifier_winter_wyvern_winters_curse_aura")
	end
	-- Modifier names (#13): the 7.42 game files (resource/localization/abilities_english.txt, 2026-12-11 extract) have
	-- a DOTA_Tooltip_ key for each: modifier_ghost_state ("Ghost Form"), modifier_item_ethereal_blade_ethereal
	-- ("Ether Blast"), modifier_necrolyte_ghost_shroud_active, modifier_pugna_decrepify, and Death Seeker's
	-- modifier_necrophos_death_seeker_ethereal (the old modifier_necrolyte_death_seeker has no key: a Necrophos in
	-- Death Seeker's ethereal form read as not ethereal).
	local deathSeekerLogAt = {}
	function Fu.IsInEtherealForm(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if unit:HasModifier("modifier_necrophos_death_seeker_ethereal") then
			local name = unit:GetUnitName()
			if DotaTime() >= (deathSeekerLogAt[name] or -999) then
				deathSeekerLogAt[name] = DotaTime() + 5
				print(
					string.format(
						"[SHy-ETHEREAL] t=%.0f %s sees %s ethereal=death_seeker",
						DotaTime(),
						GetBot():GetUnitName(),
						name
					)
				)
			end
			return true
		end
		return unit:HasModifier("modifier_ghost_state")
			or unit:HasModifier("modifier_item_ethereal_blade_ethereal")
			or unit:HasModifier("modifier_necrolyte_ghost_shroud_active")
			or unit:HasModifier("modifier_pugna_decrepify")
	end
	function Fu.HasForbiddenModifier(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		for _, modifierName in pairs(Fu.Buff["enemy_is_immune"]) do
			if unit:HasModifier(modifierName) then
				return true
			end
		end
		if unit:IsHero() then
			local nearbyAllies = Fu.GetNearbyHeroes(unit, 800, false, BOT_MODE_NONE)
			if nearbyAllies ~= nil and #nearbyAllies >= 2 then
				for _, modifierName in pairs(Fu.Buff["enemy_is_undead"]) do
					if unit:HasModifier(modifierName) then
						return true
					end
				end
			end
			if not unit:IsBot() then
				local playerId = unit:GetPlayerID()
				local kills = GetHeroKills(playerId)
				local deaths = GetHeroDeaths(playerId)
				if deaths >= 6 and kills <= 6 and kills / deaths <= 0.3 then
					return true
				end
			end
		else
			if FrostbiteRules.UnitBlocksAttack(unit, GetTeam()) or unit:HasModifier("modifier_fountain_glyph") then
				return true
			end
		end
		return false
	end
	function Fu.ShouldEscape(bot)
		if not Fu.IsUnitValid(bot) then
			return false
		end
		local attackingAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_ATTACK)
		if #attackingAllies > 0 and Fu.GetHP(bot) > 0.16 then
			return false
		end
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
		if bot:WasRecentlyDamagedByAnyHero(2.0) or bot:WasRecentlyDamagedByTower(2.0) or #nearbyEnemies >= 2 then
			return true
		end
		return false
	end
	-- Chain disables (#228, bots/lib/systems/chain_rules.lua): while this bot holds a stun for an enemy hero, that
	-- hero counts as free once his stun is about to end, so the hero file orders the next stun in time. Loaded on
	-- first use; with no hold anywhere it costs one compare.
	local chainRules = nil
	-- True when this bot holds a chained disable on the enemy hero and its time left is down to what it needs.
	local function ChainReleased(unit)
		if chainRules == nil then
			local ok, chain = pcall(require, GetScriptDirectory() .. "/lib/systems/chain_rules")
			chainRules = ok and chain or false
		end
		if chainRules and chainRules.live > 0 then
			local ok, free = pcall(chainRules.ReleaseEarly, GetBot(), unit)
			if ok and free then
				return true
			end
			if not ok and not chainRules.errorPrinted then
				chainRules.errorPrinted = true
				print(string.format("[SHy-CHAIN] t=%.0f - error where=isdisabled err=%s", DotaTime(), tostring(free)))
			end
		end
		return false
	end
	function Fu.IsDisabled(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if unit:GetTeam() ~= GetTeam() and unit:CanBeSeen() then
			if ChainReleased(unit) then
				return false
			end
			return unit:IsRooted() or unit:IsStunned() or unit:IsHexed() or unit:IsNightmared() or Fu.IsTaunted(unit)
		else
			if unit:IsStunned() and Fu.GetRemainStunTime(unit) > 0.8 then
				return true
			end
			if
				unit:IsSilenced()
				and not unit:HasModifier("modifier_item_mask_of_madness_berserk")
				and Fu.IsWithoutTarget(unit)
			then
				return true
			end
			return unit:IsRooted() or unit:IsHexed() or unit:IsNightmared() or Fu.IsTaunted(unit)
		end
	end
	-- For a stun or hex target pick (#228, game 174 7:52: Crystal Maiden's Frostbite rooted and disarmed Lion, and
	-- Wraith King's Wraithfire Blast went to Mars because every pick skipped Fu.IsDisabled / IsDisarmed heroes). A
	-- root or a disarm alone leaves the enemy hero able to cast and channel, so he stays a target; the cast guard
	-- (chain_rules.lua, root-follow) times the stun to land as the root ends, or at once on a channel or a kill.
	-- Allies and unseen units: the same answer as Fu.IsDisabled.
	function Fu.IsHardDisabled(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if unit:GetTeam() ~= GetTeam() and unit:CanBeSeen() then
			if ChainReleased(unit) then
				return false
			end
			return unit:IsStunned() or unit:IsHexed() or unit:IsNightmared() or Fu.IsTaunted(unit)
		end
		return Fu.IsDisabled(unit)
	end
	function Fu.IsTaunted(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if not unit:CanBeSeen() then
			return false
		end
		return unit:HasModifier("modifier_axe_berserkers_call")
			or unit:HasModifier("modifier_legion_commander_duel")
			or unit:HasModifier("modifier_winter_wyvern_winters_curse")
			or unit:HasModifier("modifier_winter_wyvern_winters_curse_aura")
	end
	function Fu.IsMoving(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if not unit:IsAlive() then
			return false
		end
		local futureLocation = unit:GetExtrapolatedLocation(0.6)
		if GetUnitToLocationDistance(unit, futureLocation) > unit:GetCurrentMovementSpeed() * 0.45 then
			return true
		end
		return false
	end
	function Fu.IsRunning(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if not unit:IsAlive() then
			return false
		end
		return unit:GetAnimActivity() == ACTIVITY_RUN
	end
	function Fu.IsAttacking(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local activity = unit:GetAnimActivity()
		if activity ~= ACTIVITY_ATTACK and activity ~= ACTIVITY_ATTACK2 then
			return false
		end
		if unit:GetAttackPoint() > unit:GetAnimCycle() * 0.99 then
			return true
		end
		return false
	end
	function Fu.IsChasingTarget(unit, target)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if
			Fu.IsRunning(unit)
			and Fu.IsRunning(target)
			and unit:IsFacingLocation(target:GetLocation(), 20)
			and not target:IsFacingLocation(unit:GetLocation(), 150)
		then
			return true
		end
		return false
	end
	function Fu.IsRealInvisible(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local nearbyEnemyTowers = unit:GetNearbyTowers(880, true)
		if
			unit:IsInvisible()
			and not unit:HasModifier("modifier_item_dustofappearance")
			and not unit:HasModifier("modifier_bloodseeker_thirst_vision")
			and not unit:HasModifier("modifier_slardar_amplify_damage")
			and not unit:HasModifier("modifier_sniper_assassinate")
			and not unit:HasModifier("modifier_bounty_hunter_track")
			and not unit:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and #nearbyEnemyTowers == 0
		then
			return true
		end
		return false
	end
	function Fu.GetModifierTime(unit, modifierName)
		if not Fu.IsUnitValid(unit) then
			return 0
		end
		if not unit:HasModifier(modifierName) then
			return 0
		end
		local modifierCount = unit:NumModifiers()
		for i = 0, modifierCount do
			if unit:GetModifierName(i) == modifierName then
				return unit:GetModifierRemainingDuration(i)
			end
		end
		return 0
	end
	function Fu.GetModifierCount(unit, modifierName)
		if not Fu.IsUnitValid(unit) then
			return 0
		end
		if not unit:HasModifier(modifierName) then
			return 0
		end
		local modifierCount = unit:NumModifiers()
		for i = 0, modifierCount do
			if unit:GetModifierName(i) == modifierName then
				return unit:GetModifierStackCount(i)
			end
		end
		return 0
	end
	function Fu.GetUniqueModifierCount(unit, modifierName)
		if not Fu.IsUnitValid(unit) then
			return 0
		end
		if not unit:HasModifier(modifierName) then
			return 0
		end
		local count = 0
		local modifierCount = unit:NumModifiers()
		for i = 0, modifierCount do
			if unit:GetModifierName(i) == modifierName then
				count = count + 1
			end
		end
		return count
	end
	function Fu.GetRemainStunTime(unit)
		if not Fu.IsUnitValid(unit) then
			return 0
		end
		if not unit:HasModifier("modifier_stunned") then
			return 0
		end
		local modifierCount = unit:NumModifiers()
		for i = 0, modifierCount do
			if unit:GetModifierName(i) == "modifier_stunned" then
				return unit:GetModifierRemainingDuration(i)
			end
		end
		return 0
	end
	function Fu.CannotBeKilled(attacker, target)
		if not Fu.IsUnitValid(attacker) then
			return false
		end
		return Fu.IsValidHero(target)
			and (
				Fu.GetModifierTime(target, "modifier_dazzle_shallow_grave") > 0.6
					and Fu.GetHP(target) < 0.15
					and (attacker == nil or attacker:GetUnitName() ~= "npc_dota_hero_axe")
				or Fu.GetModifierTime(target, "modifier_oracle_false_promise_timer") > 0.6
				or target:HasModifier("modifier_skeleton_king_reincarnation_scepter_active")
				or target:HasModifier("modifier_item_helm_of_the_undying_active")
				or target:HasModifier("modifier_item_aeon_disk_buff")
				or target:HasModifier("modifier_abaddon_borrowed_time")
			)
	end
	-- #482: Wraith King in his Wraith form (Vampiric Spirit) dies when it ends; damage on him is wasted, a disable is
	-- not (bots/lib/systems/wraith_rules.lua).
	function Fu.IsWraithForm(unit)
		if not Fu.IsValidHero(unit) then
			return false
		end
		local WraithRules = require(GetScriptDirectory() .. "/lib/systems/wraith_rules")
		return WraithRules.IsWraith(function(name)
			return unit:HasModifier(name)
		end)
	end
	function Fu.IsDamageWasted(unit)
		return Fu.IsWraithForm(unit) and unit:GetTeam() ~= GetTeam()
	end
	function Fu.CanIgnoreLowHp(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return Fu.GetModifierTime(unit, "modifier_dazzle_shallow_grave") > 0.6
			or Fu.GetModifierTime(unit, "modifier_oracle_false_promise_timer") > 0.6
	end
	-- #375: a bot that casts Shallow Grave or False Promise on itself notes when it ends (bot._graveUntil: now + cast
	-- point + the ability's duration), for the TP home under it (ability_item_usage_generic.lua, Usage.GraveTp). An
	-- ally's cast is read from the modifier there.
	function Fu.NoteSaveCast(bot, ability, target)
		if bot == nil or ability == nil or target ~= bot then
			return
		end
		local name = ability:GetName()
		if name ~= "dazzle_shallow_grave" and name ~= "oracle_false_promise" then
			return
		end
		local duration = ability:GetSpecialValueFloat("duration") or 0
		if duration > 0 then
			bot._graveUntil = DotaTime() + (ability:GetCastPoint() or 0) + duration
		end
	end
	-- #375 (maintainer, 2026-12-13): was the bot already retreating when Shallow Grave / False Promise landed on it?
	-- Called every frame with retreat's final desire (mode_retreat_generic.lua): it keeps the last time that desire was
	-- high (bot._retreatHighAt), and when the modifier is first seen notes bot._saveLanding = { at, leaving }
	-- (RetreatRules.RetreatingAtLanding), kept until the modifier is gone.
	function Fu.NoteSaveLanding(bot, desire)
		local RetreatRules = require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
		local now = DotaTime()
		local graved = bot:HasModifier("modifier_dazzle_shallow_grave")
			or bot:HasModifier("modifier_oracle_false_promise_timer")
		if not graved then
			bot._saveLanding = nil
			if type(desire) == "number" and desire >= RetreatRules.GRAVE_RETREAT_DESIRE then
				bot._retreatHighAt = now
			end
			return
		end
		if bot._saveLanding == nil then
			bot._saveLanding = {
				at = now,
				leaving = RetreatRules.RetreatingAtLanding(
					bot:GetActiveMode() == BOT_MODE_RETREAT,
					now,
					bot._retreatHighAt
				),
			}
		end
	end
	-- Was the bot leaving when its Shallow Grave / False Promise landed (bot._saveLanding.leaving)? Its readers
	-- (Retreat.SaveBuffOff inside retreat's desire, Usage.GraveLeaving in the item think) run before the note at the
	-- end of retreat's desire, so on the landing think they read no note: games 319/320 (#375) printed
	-- `grave-retreat keep=off why=fight leaving=false`, then 0.2-0.4 s later `keep=on why=leave leaving=true`, and
	-- Valve's evasive mode took the bot in that gap (game 320 t=1805 beastmaster `[SHy-AOE] ... mode=evasive_maneuvers`).
	-- So the first read takes the note itself: the same answer the end of the desire gives (taken once, from the same
	-- active mode and the last high-desire time, which only moves while the bot has no buff).
	function Fu.SaveLandingLeaving(bot)
		if bot._saveLanding == nil then
			Fu.NoteSaveLanding(bot, nil)
		end
		local landing = bot._saveLanding
		return landing ~= nil and landing.leaving == true
	end
	-- Seconds of Shallow Grave / False Promise left on the unit (0 without one): the modifier's time and the caster's
	-- note (RetreatRules.SaveBuffLeft).
	function Fu.SaveBuffLeft(unit)
		local modName = nil
		if unit:HasModifier("modifier_dazzle_shallow_grave") then
			modName = "modifier_dazzle_shallow_grave"
		elseif unit:HasModifier("modifier_oracle_false_promise_timer") then
			modName = "modifier_oracle_false_promise_timer"
		end
		if modName == nil then
			return 0
		end
		local RetreatRules = require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
		return RetreatRules.SaveBuffLeft(DotaTime(), unit._graveUntil, Fu.GetModifierTime(unit, modName))
	end
	function Fu.DoesSomeoneHaveModifier(units, modifierName)
		-- Was `not Fu.IsUnitValid(units)`: a list is not a unit, so this always returned false.
		if units == nil then
			return false
		end
		for _, unit in pairs(units) do
			if Fu.IsValid(unit) and unit:HasModifier(modifierName) then
				return true
			end
		end
		return false
	end
	function Fu.DoesUnitHaveTemporaryBuff(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		local unitName = unit:GetUnitName()
		if unitName == "npc_dota_hero_huskar" and Fu.GetHP(unit) < 0.6 then
			return true
		end
		for i = 0, unit:NumModifiers() - 1 do
			local remainingDuration = unit:GetModifierRemainingDuration(i)
			if remainingDuration > 0.5 or remainingDuration > -1 and remainingDuration < 0.5 then
				return true
			end
		end
		return false
	end
	function Fu.IsUnitWillGoInvisible(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		return unit:HasModifier("modifier_sandking_sand_storm")
			or unit:HasModifier("modifier_bounty_hunter_wind_walk")
			or unit:HasModifier("modifier_clinkz_wind_walk")
			or unit:HasModifier("modifier_weaver_shukuchi")
			or unit:HasModifier("modifier_oracle_false_promise") and unit:HasModifier(
				"modifier_oracle_false_promise_invis"
			)
			or unit:HasModifier("modifier_windrunner_windrun") and unit:HasModifier("modifier_windrunner_windrun_invis")
			or unit:HasModifier("modifier_item_invisibility_edge")
			or unit:HasModifier("modifier_item_invisibility_edge_windwalk")
			or unit:HasModifier("modifier_item_silver_edge")
			or unit:HasModifier("modifier_item_silver_edge_windwalk")
			-- Moonlight Shadow (game files: modifier_mirana_moonlight_shadow; datafeed: 2.5/2/1.5s fade,
			-- on Mirana and every allied hero). Game 032, 11:00: not listed, so no Dust came.
			or unit:HasModifier("modifier_mirana_moonlight_shadow")
			or unit:HasModifier("modifier_item_glimmer_cape_fade")
			or unit:HasModifier("modifier_item_glimmer_cape")
			or unit:HasModifier("modifier_item_shadow_amulet")
			or unit:HasModifier("modifier_item_shadow_amulet_fade")
			or unit:HasModifier("modifier_item_trickster_cloak_invis")
	end
	function Fu.HasInvisCounterBuff(unit)
		if not Fu.IsUnitValid(unit) then
			return false
		end
		if
			unit:HasModifier("modifier_item_dustofappearance")
			or unit:HasModifier("modifier_bounty_hunter_track")
			or unit:HasModifier("modifier_bloodseeker_thirst_vision")
			or unit:HasModifier("modifier_slardar_amplify_damage")
			or unit:HasModifier("modifier_sniper_assassinate")
			or unit:HasModifier("modifier_faceless_void_chronosphere_freeze")
		then
			return true
		end
		return false
	end
end
return installHeroState
