-- "Last will" (#48): a bot that will die in a moment casts its self-save, or a disable on the attacker, first.
-- Called once per item think from ability_item_usage_generic.lua, before the last-hit, deflect and kite steps (each
-- of those can return first: a ranged hero hit by a melee hero kites). Returns true when it owns this frame (it
-- ordered a cast, or that cast is still in its cast point).
--
-- The trigger (LastWillRules.Dying): HP gone in DYING_SECONDS (1.5s) at the fastest loss rate of the last second, HP
-- at most 50%, an enemy hero hit the bot in the last second, and two separate HP drops in that second (one nuke is
-- not a death yet) unless HP is under 20%. It runs in every mode, 1 v 1 too. Spells:
-- bots/lib/data/last_will_spells.lua (saves first, then disables; never a plain damage spell). The enemy hero has to
-- be in range only for a disable: a save goes out against an unseen attacker too (Slark in Shadow Dance, game 112).
--
-- A TP in its channel (modifier_teleporting) is broken for the cast only when the bot dies before it lands
-- (LastWillRules.TpBreak); the cast order itself ends the channel. Other channels are left alone.
--
-- Logs ([SHy-CORNERED], next to the cornered last stand):
--   last-will spell= kind=save|disable target= ttd= hp= drops= vs= the cast (once per order; a spell is not ordered
--                                                               again within ORDER_GAP)
--   last-will-none why= ttd= hp= drops= clickers= enemies=         the trigger fired and nothing went out (once per
--                                                               dying spell, NONE_GAP)
--   last-will-result spell= alive=yes|no hp= after= judge= buffSecs=
--                                                               1s after the save's buff ends, else 4s after the
--                                                               cast (LastWillRules.Verdict); alive=no at the death,
--                                                               printed by a teammate's think
--   [SHy-RETREAT] tp-break why=dying ttd= tpLeft=                 a TP channel ended for the cast
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/last_will_rules")
local EscapeRules = require(GetScriptDirectory() .. "/lib/systems/escape_rules")
local SPELLS = require(GetScriptDirectory() .. "/lib/data/last_will_spells")

local LastWill = {}

-- Casts waiting for their result line, by player ID (LastWillRules.Verdict has the timing).
LastWill.pending = {}
-- An order that did not start (still castable, not casting) after ORDER_GAP marks the spell failed for FAIL_SECS, so
-- a refused order cannot hold the bot every frame.
LastWill.ORDER_GAP = 0.4
LastWill.FAIL_SECS = 3
LastWill.NONE_GAP = 3
-- Enemy heroes looked at, and the reach of an "escape" spell whose range cannot be read.
LastWill.SEARCH = 1600
LastWill.ESCAPE_FALLBACK = 600

local function HeroShort(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

local function Deaths(playerId)
	local ok, deaths = pcall(GetHeroDeaths, playerId)
	return ok and deaths or nil
end

-- Seconds left on the bot's TP channel, nil when it is not teleporting.
local function TeleportLeft(bot)
	if not bot:HasModifier("modifier_teleporting") then
		return nil
	end
	local index = bot:GetModifierByName("modifier_teleporting")
	if index == nil or index < 0 then
		return nil
	end
	return bot:GetModifierRemainingDuration(index)
end

local function PrintResult(pending, now, alive, hp, judge)
	pcall(
		print,
		string.format(
			"[SHy-CORNERED] t=%.0f %s last-will-result spell=%s kind=%s target=%s alive=%s hp=%.2f hp0=%.2f after=%.1f judge=%s buffSecs=%s",
			now,
			pending.hero,
			pending.spell,
			pending.kind,
			pending.target,
			alive and "yes" or "no",
			hp,
			pending.hp,
			now - pending.at,
			judge,
			pending.buffSeenAt ~= nil and string.format("%.1f", (pending.buffGoneAt or now) - pending.buffSeenAt)
				or (pending.buff ~= nil and "unseen" or "-")
		)
	)
end

-- The result lines (LastWillRules.Verdict). The pending casts sit in the module table, which every bot of the team
-- shares (docs/BOT_API_RUNTIME.md): a dead bot does not think, so its teammates' thinks print its alive=no at once.
-- Its own think reads the buff and judges alive=yes.
local function ResultTick(bot, now)
	local ownId = bot:GetPlayerID()
	for playerId, pending in pairs(LastWill.pending) do
		local own = playerId == ownId
		local okAlive, alive = pcall(IsHeroAlive, playerId)
		if own then
			alive = bot:IsAlive()
		elseif not okAlive then
			alive = true
		end
		local deaths = Deaths(playerId)
		local read = {
			alive = alive,
			deathsMoved = deaths ~= nil and pending.deaths ~= nil and deaths > pending.deaths,
			own = own,
			buffOn = own and pending.buff ~= nil and bot:HasModifier(pending.buff) or false,
		}
		local verdict, judge = Rules.Verdict(pending, now, read)
		if verdict ~= "wait" then
			LastWill.pending[playerId] = nil
			if verdict == "dead" then
				PrintResult(pending, now, false, 0, judge)
			elseif verdict == "alive" then
				PrintResult(pending, now, true, Fu.GetHP(bot), judge)
			end
		end
	end
end

-- Enemy heroes near the bot (real ones), the right-clickers among them (attack target = the bot) and the target for a
-- disable: the nearest right-clicker, else the nearest enemy hero.
local function ReadEnemies(bot)
	local enemies, clickers = {}, {}
	local target, targetDist, clickTarget, clickDist = nil, 99999, nil, 99999
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, LastWill.SEARCH, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemies[#enemies + 1] = enemy
			local dist = GetUnitToUnitDistance(bot, enemy)
			if dist < targetDist then
				target, targetDist = enemy, dist
			end
			local okT, attackTarget = pcall(enemy.GetAttackTarget, enemy)
			if okT and attackTarget == bot then
				clickers[#clickers + 1] = enemy
				if dist < clickDist then
					clickTarget, clickDist = enemy, dist
				end
			end
		end
	end
	if clickTarget ~= nil then
		return enemies, clickers, clickTarget, clickDist
	end
	return enemies, clickers, target, targetDist
end

local function SpellRange(ability, spec)
	local range = 0
	if spec.rangeKey ~= nil then
		local ok, value = pcall(ability.GetSpecialValueInt, ability, spec.rangeKey)
		range = ok and tonumber(value) or 0
	end
	if range <= 0 then
		range = ability:GetCastRange() or 0
	end
	return range
end

-- One option per listed spell for LastWillRules.Pick, plus what the cast needs.
local function BuildOptions(bot, list, target, targetDist, now)
	local options = {}
	bot._lastWillFailed = bot._lastWillFailed or {}
	for index, spec in ipairs(list) do
		local ability = bot:GetAbilityByName(spec.name)
		local option = { kind = spec.kind, vs = spec.vs, spec = spec, ability = ability, ready = false }
		options[index] = option
		if
			ability ~= nil
			and not ability:IsNull()
			and ability:IsTrained()
			and not ability:IsHidden()
			and ability:IsFullyCastable()
			and now >= (bot._lastWillFailed[spec.name] or -999)
		then
			option.ready = true
			option.delay = spec.delay or 0
			option.inRange = true
			option.targetOk = true
			if spec.kind == "disable" then
				option.inRange = false
				option.targetOk = false
				if target ~= nil then
					local reach
					if spec.cast == "aoe" or spec.at == "self" then
						reach = spec.radius or 0
					else
						reach = SpellRange(ability, spec) + 50
					end
					option.inRange = targetDist <= reach
					option.targetOk = not target:IsInvulnerable() and (spec.pierces or not target:IsMagicImmune())
					if spec.speed ~= nil and spec.speed > 0 and spec.cast ~= "aoe" and spec.at ~= "self" then
						option.delay = option.delay + targetDist / spec.speed
					end
				end
			end
		end
	end
	return options
end

-- The point of an "escape" spell: away from the enemies and toward our fountain (EscapeRules.Direction, Puck's
-- escape jumps), at the spell's range.
local function EscapePoint(bot, ability, spec, enemies)
	local here = bot:GetLocation()
	local list = {}
	for _, enemy in ipairs(enemies) do
		local spot = enemy:GetLocation()
		list[#list + 1] = { x = spot.x, y = spot.y }
	end
	local home = Fu.GetTeamFountain()
	local dx, dy = EscapeRules.Direction(here.x, here.y, list, home.x, home.y)
	local range = SpellRange(ability, spec)
	if range <= 0 then
		range = LastWill.ESCAPE_FALLBACK
	end
	return Vector(here.x + dx * range, here.y + dy * range, here.z)
end

local function Cast(bot, option, target, enemies)
	local ability, spec = option.ability, option.spec
	if spec.cast == "self" then
		bot:Action_UseAbilityOnEntity(ability, bot)
		-- #375: a self Shallow Grave / False Promise notes its end for the TP home under it.
		pcall(Fu.NoteSaveCast, bot, ability, bot)
	elseif spec.cast == "unit" then
		bot:Action_UseAbilityOnEntity(ability, target)
	elseif spec.cast == "point" then
		bot:Action_UseAbilityOnLocation(ability, spec.at == "self" and bot:GetLocation() or target:GetLocation())
	elseif spec.cast == "escape" then
		bot:Action_UseAbilityOnLocation(ability, EscapePoint(bot, ability, spec, enemies))
	else
		bot:Action_UseAbility(ability)
	end
end

-- For the TP cut (bots/lib/systems/tp_cut.lua, #676): the enemy read and the cast of a save from this hero's list.
LastWill.ReadEnemies = ReadEnemies
function LastWill.CastSave(bot, ability, spec, enemies)
	Cast(bot, { ability = ability, spec = spec }, nil, enemies)
end

-- state: { ttd, hp, drops, clickers, enemies } (counts; -1 when not read).
local function LogNone(bot, now, why, state, list)
	if now < (bot._lastWillNoneAt or -999) then
		return
	end
	bot._lastWillNoneAt = now + LastWill.NONE_GAP
	local names = {}
	for _, spec in ipairs(list or {}) do
		names[#names + 1] = spec.name
	end
	pcall(
		print,
		string.format(
			"[SHy-CORNERED] t=%.0f %s last-will-none why=%s ttd=%.2f hp=%.2f drops=%d clickers=%d enemies=%d spells=%s",
			now,
			HeroShort(bot),
			why,
			state.ttd or -1,
			state.hp,
			state.drops,
			state.clickers,
			state.enemies,
			#names > 0 and table.concat(names, ",") or "-"
		)
	)
end

function LastWill.Think(bot)
	if bot == nil or bot:IsNull() or bot:IsIllusion() then
		return false
	end
	local now = DotaTime()
	ResultTick(bot, now)
	if not bot:IsAlive() then
		bot._lastWillHp = nil
		return false
	end
	local health = bot:GetHealth()
	bot._lastWillHp = Rules.HpSample(bot._lastWillHp, now, health)
	-- An order of ours: hold the frame while it starts and through its cast point (another order would cancel it).
	-- It is done once the spell is no longer castable (on cooldown). One that did not start within ORDER_GAP: that
	-- spell is skipped for FAIL_SECS.
	local order = bot._lastWillOrder
	if order ~= nil then
		local ability = bot:GetAbilityByName(order.spell)
		local castable = ability ~= nil and not ability:IsNull() and ability:IsFullyCastable()
		local casting = bot:IsCastingAbility()
		if casting and now - order.at < 1.5 then
			return true
		end
		if not castable then
			bot._lastWillOrder = nil
		elseif now - order.at < LastWill.ORDER_GAP then
			return true
		else
			bot._lastWillFailed = bot._lastWillFailed or {}
			bot._lastWillFailed[order.spell] = now + LastWill.FAIL_SECS
			bot._lastWillOrder = nil
		end
	end
	local hp = Fu.GetHP(bot)
	local ttd = Rules.SecondsToDie(bot._lastWillHp, now, health)
	if ttd == nil then
		return false
	end
	local drops = Rules.Drops(bot._lastWillHp, now, health)
	local dying = Rules.Dying(ttd, hp, bot:WasRecentlyDamagedByAnyHero(1.0), drops)
	if not dying then
		return false
	end
	local enemies, clickers, target, targetDist = ReadEnemies(bot)
	local state = { ttd = ttd, hp = hp, drops = drops, clickers = #clickers, enemies = #enemies }
	local list = SPELLS[HeroShort(bot)]
	if list == nil then
		-- #410 (maintainer, 2026-12-12: "make huskar's last will is to fight to death instead of running"): Huskar has
		-- no last-will spell, so his last will is a stand (bots/lib/systems/huskar_fight.lua; false for other heroes).
		-- Game 128: his own fight read decides whether it is one ([SHy-CORNERED] huskar last-will-stand, or
		-- last-will-skip): this trigger's raw HP samples hold his Life Break cost and fired at 44-49% HP. The frame
		-- is not taken: his own hit-back gives the attack order.
		local okStand, stands = pcall(require(GetScriptDirectory() .. "/lib/systems/huskar_fight").LastWill, bot, state)
		if okStand and stands then
			return false
		end
		LogNone(bot, now, "no-list", state, nil)
		return false
	end
	-- A hero file's own cast hold (Puck's Phase Shift, Ringmaster's whip): its channel comes first.
	if bot._castHoldUntil ~= nil and now < bot._castHoldUntil then
		LogNone(bot, now, "cast-hold", state, list)
		return false
	end
	local tpLeft = nil
	if bot:IsChanneling() then
		tpLeft = TeleportLeft(bot)
		if tpLeft == nil then
			LogNone(bot, now, "channel", state, list)
			return false
		end
		-- #375: under Shallow Grave / False Promise the bot lives at least as long as the buff (the TP home under it,
		-- Usage.GraveTp, is not broken for a disable such as Oracle's Fate's Edict).
		if not Rules.TpBreak(math.max(ttd, Fu.SaveBuffLeft(bot)), tpLeft) then
			LogNone(bot, now, "tp-lands", state, list)
			return false
		end
	elseif bot:IsCastingAbility() or bot:IsUsingAbility() then
		-- Its own cast is already going out.
		return false
	end
	if bot:IsSilenced() or bot:IsStunned() or bot:IsHexed() or bot:IsNightmared() then
		LogNone(bot, now, "disabled", state, list)
		return false
	end
	-- Physical: an enemy hero right-clicks the bot, or no enemy hero is in sight while one hits it (an invisible
	-- attacker; game 112's Slark).
	local physical = #clickers > 0 or #enemies == 0
	local options = BuildOptions(bot, list, target, targetDist, now)
	local pick, why = Rules.Pick(options, { ttd = ttd, physical = physical })
	if pick == nil then
		LogNone(bot, now, why, state, list)
		return false
	end
	local option = options[pick]
	local targetName = option.spec.kind == "disable" and target ~= nil and HeroShort(target) or "self"
	if tpLeft ~= nil then
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tp-break why=dying ttd=%.2f tpLeft=%.2f spell=%s hp=%.2f",
				now,
				HeroShort(bot),
				ttd,
				tpLeft,
				option.spec.name,
				hp
			)
		)
	end
	Cast(bot, option, target, enemies)
	bot._lastWillOrder = { spell = option.spec.name, at = now }
	local playerId = bot:GetPlayerID()
	-- A second cast while the first still waits (Weaver's Time Lapse, then Shukuchi): the first gets its line now.
	local previous = LastWill.pending[playerId]
	if previous ~= nil then
		PrintResult(previous, now, true, hp, "recast")
	end
	LastWill.pending[playerId] = {
		hero = HeroShort(bot),
		spell = option.spec.name,
		kind = option.spec.kind,
		buff = option.spec.buff,
		target = targetName,
		at = now,
		hp = hp,
		deaths = Deaths(playerId),
	}
	pcall(
		print,
		string.format(
			"[SHy-CORNERED] t=%.0f %s last-will spell=%s kind=%s target=%s ttd=%.2f hp=%.2f drops=%d vs=%s clickers=%d enemies=%d tp=%s",
			now,
			HeroShort(bot),
			option.spec.name,
			option.spec.kind,
			targetName,
			ttd,
			hp,
			drops,
			physical and "physical" or "magic",
			#clickers,
			#enemies,
			tpLeft ~= nil and "break" or "no"
		)
	)
	return true
end

return LastWill
