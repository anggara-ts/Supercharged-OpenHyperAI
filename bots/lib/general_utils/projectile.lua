-- Shared helper: projectile.
local function installProjectile(Fu)
	-- Projectile timing for the dodge items (#134). Pure math in bots/lib/systems/dodge_rules.lua.
	local DodgeRules = require(GetScriptDirectory() .. "/lib/systems/dodge_rules")
	Fu.DodgeRules = DodgeRules
	function Fu.IsAllyUnitSpell(abilityName)
		return Fu.Skill["sAllyUnitAbilityIndex"][abilityName] == true
	end
	function Fu.IsProjectileUnitSpell(abilityName)
		return Fu.Skill["sProjectileAbilityIndex"][abilityName] == true
	end
	function Fu.IsOnlyProjectileSpell(abilityName)
		return Fu.Skill["sOnlyProjectileAbilityIndex"][abilityName] == true
	end
	function Fu.IsStunProjectileSpell(abilityName)
		return Fu.Skill["sStunProjectileAbilityIndex"][abilityName] == true
	end
	-- Find* return what the Is* helpers saw (the projectile, or the casting enemy and its ability), for the
	-- [SHy-DODGE] log; each Is* is Find* ~= nil, so its callers get the same true/false as before.
	function Fu.IsWillBeCastUnitTargetSpell(unit, range)
		return Fu.FindWillBeCastUnitTargetSpell(unit, range) ~= nil
	end
	function Fu.FindWillBeCastUnitTargetSpell(unit, range)
		if range > 1600 then
			range = 1600
		end
		local nearbyEnemies = Fu.GetNearbyHeroes(unit, range, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				enemyHero ~= nil
				and enemyHero:IsAlive()
				and (enemyHero:IsCastingAbility() or enemyHero:IsUsingAbility())
				and enemyHero:IsFacingLocation(unit:GetLocation(), 20)
			then
				local activeAbility = enemyHero:GetCurrentActiveAbility()
				if activeAbility ~= nil and activeAbility:GetBehavior() == ABILITY_BEHAVIOR_UNIT_TARGET then
					local abilityName = activeAbility:GetName()
					if not Fu.IsAllyUnitSpell(abilityName) then
						if Fu.IsInRange(enemyHero, unit, 330) or not Fu.IsProjectileUnitSpell(abilityName) then
							if not Fu.IsHumanPlayer(enemyHero) then
								return enemyHero, activeAbility
							else
								local animCycle = enemyHero:GetAnimCycle()
								local castPoint = activeAbility:GetCastPoint()
								if animCycle > 0.1 and castPoint * (1 - animCycle) < 0.27 then
									return enemyHero, activeAbility
								end
							end
						end
					end
				end
			end
		end
		return nil
	end
	function Fu.IsWillBeCastPointSpell(unit, range)
		return Fu.FindWillBeCastPointSpell(unit, range) ~= nil
	end
	function Fu.FindWillBeCastPointSpell(unit, range)
		local nearbyEnemies = Fu.GetNearbyHeroes(unit, range, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				enemyHero ~= nil
				and enemyHero:IsAlive()
				and (enemyHero:IsCastingAbility() or enemyHero:IsUsingAbility())
				and enemyHero:IsFacingLocation(unit:GetLocation(), 50)
			then
				local activeAbility = enemyHero:GetCurrentActiveAbility()
				if activeAbility ~= nil then
					if
						activeAbility:GetBehavior() == ABILITY_BEHAVIOR_POINT
						or activeAbility:GetBehavior() == ABILITY_BEHAVIOR_NO_TARGET
						or activeAbility:GetBehavior() == 48
					then
						return enemyHero, activeAbility
					end
				end
			end
		end
		return nil
	end
	function Fu.IsProjectileIncoming(unit, range)
		return Fu.FindProjectileIncoming(unit, range) ~= nil
	end
	-- accept (optional, #134): a function(projectile) -> true|false; the finder then returns the first projectile
	-- that passes its own filter and accept (the dodge items pass a time-to-impact check). Without it: as before.
	function Fu.FindProjectileIncoming(unit, range, accept)
		local projectiles = unit:GetIncomingTrackingProjectiles()
		for _, projectile in pairs(projectiles) do
			if
				projectile.is_dodgeable
				and not projectile.is_attack
				and GetUnitToLocationDistance(unit, projectile.location) < range
				and (projectile.caster == nil or projectile.caster:GetTeam() ~= GetTeam())
				and not Fu.IsPassiveProcProjectile(unit, projectile)
				and (projectile.ability ~= nil and not Fu.IsOnlyProjectileSpell(projectile.ability:GetName()) and (projectile.ability:GetName() ~= "medusa_mystic_snake" or projectile.caster == nil or projectile.caster:GetUnitName() == "npc_dota_hero_medusa"))
				and not Fu.IsEndedChargeProjectile(unit, projectile)
				and not Fu.IsFriendlySpellProjectile(unit, projectile)
				and (accept == nil or accept(projectile))
			then
				return projectile
			end
		end
		return nil
	end
	-- (#621, headless game 294) A projectile from a passive item or ability proc (no cast: Rattlecage, Moon Glaive, ...;
	-- the rule and its sources: DodgeRules.PassiveProc in bots/lib/systems/dodge_rules.lua) is not dodged: the three
	-- tracking finders below and Manta's dodge (bots/lib/systems/dispel.lua) skip it. The handle reads are pcall'd
	-- (whether an enemy's item handle answers IsPassive in game is unverified; GetBehavior answered in game 294).
	-- [SHy-DODGE] t= <reader> dodge-skip why=passive-proc spell= target= by=list|passive|behavior (the reading bot,
	-- at most every 3s).
	function Fu.IsPassiveProcProjectile(unit, projectile)
		local ability = projectile ~= nil and projectile.ability or nil
		if ability == nil then
			return false
		end
		local okName, name = pcall(ability.GetName, ability)
		local okPassive, passive = pcall(ability.IsPassive, ability)
		local okBehavior, behavior = pcall(ability.GetBehavior, ability)
		local proc, by = Fu.DodgeRules.PassiveProc(
			okName and name or nil,
			okPassive and passive or nil,
			okBehavior and behavior or nil
		)
		if not proc then
			return false
		end
		local reader = GetBot()
		local now = DotaTime()
		if reader ~= nil and now >= (reader._passiveProcSkipLogAt or -99) then
			reader._passiveProcSkipLogAt = now + 3
			print(
				string.format(
					"[SHy-DODGE] t=%.0f %s dodge-skip why=passive-proc spell=%s target=%s by=%s",
					now,
					(string.gsub(reader:GetUnitName(), "npc_dota_hero_", "")),
					tostring(okName and name or "?"),
					unit == reader and "self" or (string.gsub(tostring(unit:GetUnitName()), "npc_dota_hero_", "")),
					by
				)
			)
		end
		return true
	end
	-- #344 game 107: tracking projectiles that carry an ability but are attacks in the game (an attack modifier). Lotus
	-- Orb and Linken's Sphere answer targeted spells only, so a unit-target dodge item is not spent on them. t=1507
	-- `viper item=lotus_orb target=death_prophet spell=templar_assassin_meld why=projectile`, and Death Prophet's
	-- Eul's at 18:16, 20:14 and 22:30 on the same Meld hit: the caster-name filter below did not catch her (the projectile's
	-- caster is likely nil while she is invisible; unverified). Valve datafeed (hero_id=46, 2026-12-03): "If Meld's
	-- invisibility is broken by attacking an enemy, Lanaya's attack will deal bonus damage", target_type 0 (no unit
	-- target), so the projectile is her attack. Only the names seen in game logs (games
	-- 106 and 107: meld is the only one); other attack modifiers that fly as an ability projectile are unverified.
	Fu.AttackModifierProjectiles = { templar_assassin_meld = true }
	function Fu.IsAttackModifierProjectile(abilityName)
		return Fu.AttackModifierProjectiles[abilityName] == true
	end
	-- One API read on a handle, nil when the handle lacks the method or the call errors (pcall: whether a
	-- projectile's ability answers GetTargetTeam / GetCaster in game is unverified).
	local function safeCall(handle, method)
		local kind = type(handle)
		if kind ~= "table" and kind ~= "userdata" or handle[method] == nil then
			return nil
		end
		local ok, value = pcall(handle[method], handle)
		if ok then
			return value
		end
		return nil
	end
	-- Live game 213 (t=946, t=1279): a projectile from a friendly spell (ally Io's Tether) without a caster passed the
	-- finders' "enemy caster" filter, and Puck spent Phase Shift on it. True when DodgeRules.FriendlySpellProjectile
	-- says the projectile at `unit` is a friendly spell: the ability targets allies only, its caster (the
	-- projectile's, else the ability's GetCaster()) is on the unit's team, or the name is on the ally-only list.
	-- [SHy-DODGE] t= <reader> dodge-skip why=ally-spell spell= target= by=target-team|caster|name (the reading bot,
	-- at most every 5s).
	function Fu.IsFriendlySpellProjectile(unit, projectile)
		local ability = projectile.ability
		if ability == nil then
			return false
		end
		local name = safeCall(ability, "GetName")
		local caster = projectile.caster
		if caster == nil then
			caster = safeCall(ability, "GetCaster")
		end
		local casterTeam = nil
		if caster ~= nil and safeCall(caster, "IsNull") ~= true then
			casterTeam = safeCall(caster, "GetTeam")
		end
		local friendly, by = DodgeRules.FriendlySpellProjectile(
			safeCall(ability, "GetTargetTeam"),
			casterTeam,
			safeCall(unit, "GetTeam"),
			name ~= nil and Fu.IsAllyUnitSpell(name)
		)
		if not friendly then
			return false
		end
		local reader = GetBot()
		local now = DotaTime()
		if reader ~= nil and (reader._friendlySpellSkipLogAt == nil or now >= reader._friendlySpellSkipLogAt) then
			reader._friendlySpellSkipLogAt = now + 5
			print(
				string.format(
					"[SHy-DODGE] t=%.0f %s dodge-skip why=ally-spell spell=%s target=%s by=%s",
					now,
					(string.gsub(reader:GetUnitName(), "npc_dota_hero_", "")),
					tostring(name),
					unit == reader and "self"
						or (string.gsub(tostring(safeCall(unit, "GetUnitName")), "npc_dota_hero_", "")),
					by
				)
			)
		end
		return true
	end
	function Fu.IsUnitTargetProjectileIncoming(unit, range)
		return Fu.FindUnitTargetProjectileIncoming(unit, range) ~= nil
	end
	function Fu.FindUnitTargetProjectileIncoming(unit, range, accept)
		local projectiles = unit:GetIncomingTrackingProjectiles()
		for _, projectile in pairs(projectiles) do
			if
				not projectile.is_attack
				and GetUnitToLocationDistance(unit, projectile.location) < range
				and (projectile.caster == nil or projectile.caster:GetTeam() ~= unit:GetTeam() and projectile.caster:IsHero() and projectile.caster:GetUnitName() ~= "npc_dota_hero_antimage" and projectile.caster:GetUnitName() ~= "npc_dota_hero_templar_assassin")
				and (projectile.ability ~= nil and (projectile.ability:GetName() ~= "medusa_mystic_snake" or projectile.caster == nil or projectile.caster:GetUnitName() == "npc_dota_hero_medusa"))
				and not Fu.IsAttackModifierProjectile(projectile.ability:GetName())
				and not Fu.IsPassiveProcProjectile(unit, projectile)
				and (projectile.ability:GetBehavior() == ABILITY_BEHAVIOR_UNIT_TARGET or not Fu.IsOnlyProjectileSpell(
					projectile.ability:GetName()
				))
				and not Fu.IsEndedChargeProjectile(unit, projectile)
				and not Fu.IsFriendlySpellProjectile(unit, projectile)
				and (accept == nil or accept(projectile))
			then
				return projectile
			end
		end
		return nil
	end
	function Fu.IsStunProjectileIncoming(unit, range)
		local projectiles = unit:GetIncomingTrackingProjectiles()
		for _, projectile in pairs(projectiles) do
			if
				not projectile.is_attack
				and GetUnitToLocationDistance(unit, projectile.location) < range
				and projectile.ability ~= nil
				and Fu.IsStunProjectileSpell(projectile.ability:GetName())
			then
				return true
			end
		end
		return false
	end
	-- #343: an enemy Spirit Breaker charging `unit` (bots/lib/systems/incoming_charge_rules.lua: his own charge
	-- modifier, heading at the unit or the distance closing at about his speed, within 2500). Returns him, the seconds
	-- until he lands (nil: no speed known) and the verdict ("heading" | "closing"), or nil. The distance is sampled at
	-- most every SAMPLE_GAP seconds per unit; in between the last answer is kept (with the ETA moved on by the time
	-- passed). The state lives on the reading bot (bot._incomingCharge, keyed by the unit's player ID or name).
	local IncomingChargeRules = require(GetScriptDirectory() .. "/lib/systems/incoming_charge_rules")
	Fu.IncomingChargeRules = IncomingChargeRules
	local function chargingBreaker(unit)
		local best, bestDist = nil, nil
		for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
			if
				enemy ~= nil
				and not enemy:IsNull()
				and enemy:IsAlive()
				and enemy:CanBeSeen()
				and enemy:GetTeam() ~= unit:GetTeam()
				and enemy:HasModifier("modifier_spirit_breaker_charge_of_darkness")
			then
				local dist = GetUnitToUnitDistance(unit, enemy)
				if dist <= IncomingChargeRules.MAX_DIST and (bestDist == nil or dist < bestDist) then
					best, bestDist = enemy, dist
				end
			end
		end
		return best, bestDist
	end
	function Fu.IncomingCharge(unit)
		if unit == nil or unit:IsNull() or not unit:IsAlive() then
			return nil
		end
		local reader = GetBot()
		reader._incomingCharge = reader._incomingCharge or {}
		local okId, playerId = pcall(unit.GetPlayerID, unit)
		local key = okId and playerId ~= nil and playerId >= 0 and playerId or unit:GetUnitName()
		local state = reader._incomingCharge[key]
		local now = DotaTime()
		if state ~= nil and state.lastAt ~= nil and now - state.lastAt < IncomingChargeRules.SAMPLE_GAP then
			if state.verdict == nil then
				return nil
			end
			local eta = state.eta ~= nil and math.max(0, state.eta - (now - state.lastAt)) or nil
			return state.breaker, eta, state.verdict
		end
		local breaker, dist = chargingBreaker(unit)
		if breaker == nil then
			reader._incomingCharge[key] = nil
			return nil
		end
		if state == nil or state.breaker ~= breaker then
			state = { breaker = breaker, samples = {} }
			reader._incomingCharge[key] = state
		end
		state.lastAt = now
		IncomingChargeRules.Sample(state.samples, now, dist)
		local velocity = breaker:GetVelocity()
		local from, to = breaker:GetLocation(), unit:GetLocation()
		local speed = breaker:GetCurrentMovementSpeed()
		state.verdict, state.angle, state.rate = IncomingChargeRules.HeadedAt({
			vx = velocity ~= nil and velocity.x or 0,
			vy = velocity ~= nil and velocity.y or 0,
			dx = to.x - from.x,
			dy = to.y - from.y,
			speed = speed,
			samples = state.samples,
		})
		state.dist = dist
		state.eta = IncomingChargeRules.Eta(dist, state.rate, speed)
		if state.verdict == nil then
			return nil
		end
		return breaker, state.eta, state.verdict
	end
	-- #343: a disable on its way to `unit`: a stun projectile within range (Fu.IsStunProjectileIncoming), or an enemy
	-- Spirit Breaker's charge at it (Fu.IncomingCharge) within range.
	-- (game 104 fix) Is Spirit Breaker's charge in the unit's incoming tracking projectiles? It is listed there (one
	-- sample, docs/BOT_API_RUNTIME.md), so a dodge item's projectile read may answer it as well as the charge read.
	function Fu.IsChargeTrackingProjectile(projectile)
		if projectile == nil or projectile.ability == nil then
			return false
		end
		local ok, name = pcall(projectile.ability.GetName, projectile.ability)
		return ok and name == "spirit_breaker_charge_of_darkness"
	end
	-- (game 106 fix) A charge projectile whose Spirit Breaker no longer charges: the listed projectile outlives a
	-- cancelled charge (game 106 t=1612 and t=1741: Viper's Lotus Orb on Death Prophet and her own Eul's answered
	-- spirit_breaker_charge_of_darkness why=projectile kind=tracking after he had cancelled, 475 and 990-1230 from
	-- her). Ended only when he is seen and his own modifier_spirit_breaker_charge_of_darkness is gone (the modifier
	-- Fu.IncomingCharge reads); an unseen caster keeps the projectile (a charge from the fog is still dodged). Whether
	-- the listed charge carries its caster is unverified (docs/BOT_API_RUNTIME.md names only its ability handle): with
	-- no caster, ended when an enemy Spirit Breaker is in sight, every enemy Spirit Breaker is, and no enemy hero in
	-- sight has the charge buff (src=lookup; src=caster when the projectile names him).
	-- [SHy-DODGE] t= <hero> dodge-skip why=charge-ended target= dist= src= (the reading bot, at most every 3s).
	function Fu.IsEndedChargeProjectile(unit, projectile)
		if not Fu.IsChargeTrackingProjectile(projectile) then
			return false
		end
		local caster, src = projectile.caster, "caster"
		if caster == nil or caster:IsNull() then
			caster, src = nil, "lookup"
			for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
				if enemy ~= nil and not enemy:IsNull() then
					local seen = enemy:CanBeSeen()
					if seen and enemy:HasModifier("modifier_spirit_breaker_charge_of_darkness") then
						return false
					end
					if enemy:GetUnitName() == "npc_dota_hero_spirit_breaker" then
						if not seen then
							return false
						end
						caster = enemy
					end
				end
			end
			if caster == nil then
				return false
			end
		elseif not caster:CanBeSeen() then
			return false
		elseif caster:HasModifier("modifier_spirit_breaker_charge_of_darkness") then
			return false
		end
		local reader = GetBot()
		local now = DotaTime()
		if reader ~= nil and now >= (reader._chargeEndedSkipLogAt or -99) then
			reader._chargeEndedSkipLogAt = now + 3
			print(
				string.format(
					"[SHy-DODGE] t=%.0f %s dodge-skip why=charge-ended target=%s dist=%.0f src=%s",
					now,
					(string.gsub(reader:GetUnitName(), "npc_dota_hero_", "")),
					unit == reader and "self" or (string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
					GetUnitToUnitDistance(unit, caster),
					src
				)
			)
		end
		return true
	end
	function Fu.IsChargeInTrackingProjectiles(unit)
		local okList, projectiles = pcall(unit.GetIncomingTrackingProjectiles, unit)
		if not okList or projectiles == nil then
			return false
		end
		for _, projectile in pairs(projectiles) do
			if Fu.IsChargeTrackingProjectile(projectile) then
				return true
			end
		end
		return false
	end
	function Fu.IsDisableIncoming(unit, range)
		if Fu.IsStunProjectileIncoming(unit, range) then
			return true
		end
		local breaker = Fu.IncomingCharge(unit)
		return breaker ~= nil and GetUnitToUnitDistance(unit, breaker) <= range
	end
	function Fu.IsAttackProjectileIncoming(unit, range)
		local projectiles = unit:GetIncomingTrackingProjectiles()
		for _, projectile in pairs(projectiles) do
			if projectile.is_attack and GetUnitToLocationDistance(unit, projectile.location) < range then
				return true
			end
		end
		return false
	end
	function Fu.IsNotAttackProjectileIncoming(unit, range)
		return Fu.FindNotAttackProjectileIncoming(unit, range) ~= nil
	end
	function Fu.FindNotAttackProjectileIncoming(unit, range, accept)
		local projectiles = unit:GetIncomingTrackingProjectiles()
		for _, projectile in pairs(projectiles) do
			if
				not projectile.is_attack
				and GetUnitToLocationDistance(unit, projectile.location) < range
				and not Fu.IsPassiveProcProjectile(unit, projectile)
				and (projectile.caster == nil or projectile.caster:GetTeam() ~= unit:GetTeam())
				and (projectile.ability ~= nil and (projectile.ability:GetName() ~= "medusa_mystic_snake" or projectile.caster == nil or projectile.caster:GetUnitName() == "npc_dota_hero_medusa"))
				and not Fu.IsFriendlySpellProjectile(unit, projectile)
				and (accept == nil or accept(projectile))
			then
				return projectile
			end
		end
		return nil
	end

	-- [SHy-API] (#134): the fields a projectile table really has (the docs and this API differ), once per script
	-- VM and kind, e.g. "location=userdata ability=table velocity=userdata radius=number".
	local fieldsLogged = {}
	local function logProjectileFields(kind, projectile)
		if fieldsLogged[kind] or type(projectile) ~= "table" then
			return
		end
		fieldsLogged[kind] = true
		local parts = {}
		for key, value in pairs(projectile) do
			parts[#parts + 1] = tostring(key) .. "=" .. type(value)
		end
		table.sort(parts)
		print(
			string.format(
				"[SHy-API] t=%.0f %s %s-projectile fields: %s",
				DotaTime(),
				(string.gsub(GetBot():GetUnitName(), "npc_dota_hero_", "")),
				kind,
				table.concat(parts, " ")
			)
		)
	end
	local function vectorXY(value)
		if value == nil then
			return nil
		end
		local ok, x, y = pcall(function()
			return value.x, value.y
		end)
		if ok and type(x) == "number" and type(y) == "number" then
			return x, y
		end
		return nil
	end
	local function unitRadius(unit)
		local ok, radius = pcall(unit.GetBoundingRadius, unit)
		if ok and type(radius) == "number" and radius > 0 then
			return radius
		end
		return DodgeRules.HERO_HULL
	end
	-- Whose projectile is it: true = our team, false = the enemy's, nil = can't tell. The caster's team first,
	-- then a player id field, then the ability name against our heroes' names (ability names start with the hero
	-- name: mirana_arrow). Field names other than ability / location / caster are not verified for linear
	-- projectiles (mode_retreat_generic.lua's IsAlliedSource reads them the same way).
	function Fu.IsAlliedProjectileSource(source, team)
		local caster = source.caster
		if caster ~= nil and caster.GetTeam ~= nil then
			local ok, casterTeam = pcall(caster.GetTeam, caster)
			if ok and casterTeam ~= nil then
				return casterTeam == team
			end
		end
		local playerId = source.playerid or source.player
		if type(playerId) == "number" and playerId >= 0 then
			return GetTeamForPlayer(playerId) == team
		end
		local abilityName = source.ability ~= nil and source.ability:GetName() or nil
		if abilityName ~= nil then
			for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
				if ally ~= nil and not ally:IsNull() then
					local short = string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")
					if string.sub(abilityName, 1, #short + 1) == short .. "_" then
						return ally:GetTeam() == team
					end
				end
			end
		end
		return nil
	end
	-- Samples per bot (the dodge items of one bot read the same projectile several times per think).
	local function samples(name)
		local bot = GetBot()
		bot._dodgeSamples = bot._dodgeSamples or {}
		local store = bot._dodgeSamples[name]
		if store == nil then
			store = {}
			bot._dodgeSamples[name] = store
		end
		local now = DotaTime()
		if now >= (store._prunedAt or -99) + 1 then
			store._prunedAt = now
			for key, sample in pairs(store) do
				if type(sample) == "table" and now - sample.t > 2 then
					store[key] = nil
				end
			end
		end
		return store, now
	end
	-- A tracking projectile flying at `unit`: its time to impact and the window for a tool of this cast point.
	-- Returns window ("now" | "wait" | "late", see DodgeRules.Window), tti, src (measured | default), first (seen
	-- for the first time in this think). The speed
	-- is the closing speed between two thinks (distance change / time); a projectile seen for the first time
	-- uses DodgeRules.DEFAULT_SPEED.
	function Fu.TrackingProjectileWindow(unit, projectile, castPoint)
		if projectile == nil or projectile.location == nil then
			return "wait", nil, "none", false
		end
		local dist = GetUnitToLocationDistance(unit, projectile.location)
		local store, now = samples("tracking")
		local abilityName = projectile.ability ~= nil and projectile.ability:GetName() or "?"
		local casterName = projectile.caster ~= nil and projectile.caster:GetUnitName() or "?"
		local key = unit:GetUnitName() .. "|" .. abilityName .. "|" .. casterName
		local sample = store[key]
		if sample == nil or now - sample.t > 0.5 or dist > sample.d + 50 then
			sample = { d = dist, t = now, first = now }
			store[key] = sample
		elseif now > sample.t then
			local measured = DodgeRules.ClosingSpeed(sample.d, sample.t, dist, now)
			if measured ~= nil then
				sample.speed = measured
			end
			sample.d, sample.t = dist, now
		end
		local speed, src = sample.speed, "measured"
		if speed == nil then
			speed, src = DodgeRules.DEFAULT_SPEED, "default"
		end
		local tti = DodgeRules.TimeToImpact(math.max(0, dist - unitRadius(unit)), speed)
		return DodgeRules.Window(tti, castPoint), tti, src, sample.first == now
	end
	-- The spell's own projectile_speed value (pcall: whether an enemy's ability handle answers it in game is
	-- unverified; 0 or an error is no speed).
	local function abilityProjectileSpeed(ability)
		if ability == nil or ability.GetSpecialValueInt == nil then
			return nil
		end
		local ok, speed = pcall(ability.GetSpecialValueInt, ability, "projectile_speed")
		if ok and type(speed) == "number" and speed > 0 then
			return speed
		end
		return nil
	end
	-- (live game 5037a70, t=673) The unit-target projectile (the Fu.FindUnitTargetProjectileIncoming filters) that
	-- hits `unit` soonest, with its time to hit, when it is within `range` or lands within `maxTti` seconds.
	-- Returns { projectile, tti, name, src, dist } or nil. tti: the distance to the unit's edge over the speed
	-- measured from two samples (Fu.TrackingProjectileWindow, kept on the reading bot per unit, spell and caster,
	-- pruned 2s after the last read), else the spell's projectile_speed (one sample), else DodgeRules.DEFAULT_SPEED
	-- (DodgeRules.TrackingSpeed; src= says which). Every incoming projectile is sampled, not only those within range,
	-- so a fast one has its second sample before it gets close. Fu.IsUnitTargetProjectileIncoming is unchanged.
	function Fu.FindUnitTargetProjectileThreat(unit, range, maxTti)
		local best = nil
		Fu.FindUnitTargetProjectileIncoming(unit, 99999, function(projectile)
			if projectile.location == nil then
				return false
			end
			local _, tti, src = Fu.TrackingProjectileWindow(unit, projectile, 0)
			local dist = GetUnitToLocationDistance(unit, projectile.location)
			if src ~= "measured" then
				local speed
				speed, src = DodgeRules.TrackingSpeed(nil, abilityProjectileSpeed(projectile.ability))
				tti = DodgeRules.TimeToImpact(math.max(0, dist - unitRadius(unit)), speed)
			end
			if tti ~= nil and (dist < range or maxTti ~= nil and tti <= maxTti) and (best == nil or tti < best.tti) then
				best = {
					projectile = projectile,
					tti = tti,
					name = projectile.ability ~= nil and projectile.ability:GetName() or "?",
					src = src,
					dist = dist,
				}
			end
			return false
		end)
		return best
	end
	-- GetLinearProjectiles once per think per bot, with each projectile's velocity: the API's velocity field when
	-- it has one (src=api), else the move since the last think (src=measured), else caster -> projectile at the
	-- spell's speed (src=caster).
	local function readLinear()
		local bot = GetBot()
		local now = DotaTime()
		local cache = bot._linearRead
		if cache ~= nil and cache.t == now then
			return cache.list
		end
		local ok, raw = pcall(GetLinearProjectiles)
		local list = {}
		local store = samples("linear")
		for _, projectile in pairs(ok and raw or {}) do
			if type(projectile) == "table" then
				logProjectileFields("linear", projectile)
				local px, py = vectorXY(projectile.location)
				local abilityName = projectile.ability ~= nil and projectile.ability:GetName() or nil
				if px ~= nil and abilityName ~= nil then
					local key = type(projectile.handle) == "number" and projectile.handle or abilityName
					local vx, vy = vectorXY(projectile.velocity)
					local src = "api"
					local prev = store[key]
					local firstAt = prev ~= nil and now - prev.t <= 0.5 and prev.firstAt or now
					if vx == nil or vx * vx + vy * vy < 1 then
						vx, vy, src = nil, nil, nil
						if prev ~= nil and prev.t < now and now - prev.t <= 0.5 then
							local dt = now - prev.t
							vx, vy, src = (px - prev.x) / dt, (py - prev.y) / dt, "measured"
						elseif prev ~= nil and prev.t == now then
							vx, vy, src = prev.vx, prev.vy, prev.src
						end
					end
					store[key] = { x = px, y = py, t = now, vx = vx, vy = vy, src = src, firstAt = firstAt }
					list[#list + 1] = {
						projectile = projectile,
						name = abilityName,
						x = px,
						y = py,
						vx = vx,
						vy = vy,
						src = src,
						first = firstAt == now,
					}
				end
			end
		end
		bot._linearRead = { t = now, list = list }
		return list
	end
	-- The dangerous linear skillshot (DodgeRules.LINEAR) that will hit `unit` soonest and that `tool`
	-- ("blink" | "cyclone" | "bkb") can answer. Returns a table { projectile, name, spec, tti, miss, window,
	-- vx, vy, src, first } or nil. window as DodgeRules.Window for a tool of this cast point; first: seen for the
	-- first time in this think. A spell BKB blocks is skipped while the unit is already magic immune.
	function Fu.FindLinearProjectileIncoming(unit, castPoint, tool)
		local best = nil
		local hpRatio = unit:GetHealth() / math.max(1, unit:GetMaxHealth())
		for _, entry in ipairs(readLinear()) do
			local spec = DodgeRules.LINEAR[entry.name]
			if
				spec ~= nil
				and DodgeRules.ToolAnswers(spec, tool)
				and DodgeRules.WorthDodging(spec, hpRatio)
				and not (spec.bkb and unit:IsMagicImmune())
				and Fu.IsAlliedProjectileSource(entry.projectile, unit:GetTeam()) ~= true
			then
				local vx, vy, src = entry.vx, entry.vy, entry.src
				local caster = entry.projectile.caster
				local casterValid = caster ~= nil and caster.GetLocation ~= nil and not caster:IsNull()
				if src == "measured" then
					-- Two samples of different casts of the same spell (no handle field) give a jump, not a speed.
					local speed = math.sqrt(vx * vx + vy * vy)
					if speed > spec.speed * 2 or speed < spec.speed * 0.4 then
						vx, vy, src = nil, nil, nil
					end
				end
				if vx == nil and casterValid then
					local cx, cy = vectorXY(caster:GetLocation())
					local dx, dy = entry.x - (cx or entry.x), entry.y - (cy or entry.y)
					local len = math.sqrt(dx * dx + dy * dy)
					if len > 1 then
						vx, vy, src = dx / len * spec.speed, dy / len * spec.speed, "caster"
					end
				end
				local radius = type(entry.projectile.radius) == "number"
						and entry.projectile.radius > 0
						and entry.projectile.radius
					or spec.radius
				local reach = radius + unitRadius(unit)
				local inRange = not casterValid or GetUnitToUnitDistance(caster, unit) <= spec.range + reach
				if vx ~= nil and inRange then
					local bx, by = vectorXY(unit:GetLocation())
					local hit, tti, miss =
						DodgeRules.LinearImpact(entry.x, entry.y, vx, vy, bx, by, radius, unitRadius(unit))
					if hit and tti ~= nil and (best == nil or tti < best.tti) then
						best = {
							projectile = entry.projectile,
							name = entry.name,
							spec = spec,
							tti = tti,
							miss = miss,
							window = DodgeRules.Window(tti, castPoint),
							vx = vx,
							vy = vy,
							src = src,
							first = entry.first,
						}
					end
				end
			end
		end
		return best
	end
	-- For the tracking-projectile [SHy-API] field dump: the dodge items call this with what they read.
	function Fu.LogTrackingProjectileFields(projectile)
		logProjectileFields("tracking", projectile)
	end
	local ignoredSelfCasts = {
		["antimage_blink"] = true,
		["arc_warden_magnetic_field"] = true,
		["arc_warden_spark_wraith"] = true,
		["arc_warden_tempest_double"] = true,
		["chaos_knight_phantasm"] = true,
		["clinkz_burning_army"] = true,
		["death_prophet_exorcism"] = true,
		["dragon_knight_elder_dragon_form"] = true,
		["juggernaut_healing_ward"] = true,
		["necrolyte_death_pulse"] = true,
		["necrolyte_sadist"] = true,
		["omniknight_guardian_angel"] = true,
		["phantom_assassin_blur"] = true,
		["pugna_nether_ward"] = true,
		["skeleton_king_mortal_strike"] = true,
		["sven_warcry"] = true,
		["sven_gods_strength"] = true,
		["templar_assassin_refraction"] = true,
		["templar_assassin_psionic_trap"] = true,
		["windrunner_windrun"] = true,
		["witch_doctor_voodoo_restoration"] = true,
	}
	function Fu.DidEnemyCastAbility()
		local bot = GetBot()
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				enemyHero ~= nil
				and enemyHero:IsAlive()
				and enemyHero:IsFacingLocation(bot:GetLocation(), 30)
				and (enemyHero:IsCastingAbility() or enemyHero:IsUsingAbility())
			then
				local activeAbility = enemyHero:GetCurrentActiveAbility()
				if activeAbility ~= nil then
					local behavior = activeAbility:GetBehavior()
					local abilityName = activeAbility:GetName()
					if
						behavior ~= ABILITY_BEHAVIOR_UNIT_TARGET
						and (enemyHero:IsBot() or enemyHero:GetLevel() >= 5)
						and not ignoredSelfCasts[abilityName]
					then
						return true
					end
					if
						behavior == ABILITY_BEHAVIOR_UNIT_TARGET
						and enemyHero:GetLevel() >= 6
						and not enemyHero:IsBot()
						and not Fu.IsAllyUnitSpell(abilityName)
						and (not Fu.IsProjectileUnitSpell(abilityName) or Fu.IsInRange(bot, enemyHero, 400))
					then
						return true
					end
				end
			end
		end
		return false
	end
end
return installProjectile
