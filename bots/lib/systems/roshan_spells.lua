-- Shared bot system: spells on Roshan (#12, game 103). Reads the bot API; the pure rules are in roshan_rules.lua
-- (RoshanRules.SpellDps, RoshanRules.SpellBlockPopper, RoshanRules.SpellBlockCast, RoshanRules.DamageKeys).
--   RoshanSpells.SpellDps(unit): a hero's spell damage per second on Roshan, for the take's group fit.
--   RoshanSpells.Think(bot, roshan): Roshan mode, in the pit: the spell block probe, and one bot pops the block.
--   RoshanSpells.BlockOpen(caster, unit): Fu.CanCastOnTargetAdvanced: the block is down after a pop (timer), so a
--     single-target spell may go on Roshan although the modifier still shows.
-- It does not require func_utils: bots/lib/general_utils/combat.lua (part of Fu) requires this file.
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")

local RoshanSpells = {}

-- Bot API ability bit fields (Dota's DOTA_UNIT_TARGET_TEAM_ENEMY 2, DOTA_ABILITY_BEHAVIOR_UNIT_TARGET 8,
-- DOTA_ABILITY_BEHAVIOR_CHANNELLED 128, DOTA_UNIT_TARGET_CREEP 2), the engine's constants when it has them.
local TEAM_ENEMY = ABILITY_TARGET_TEAM_ENEMY or 2
local BEHAVIOR_UNIT_TARGET = ABILITY_BEHAVIOR_UNIT_TARGET or 8
local BEHAVIOR_CHANNELLED = ABILITY_BEHAVIOR_CHANNELLED or 128
local BEHAVIOR_NO_TARGET = ABILITY_BEHAVIOR_NO_TARGET or 4
local BEHAVIOR_POINT = ABILITY_BEHAVIOR_POINT or 16
local BEHAVIOR_AOE = ABILITY_BEHAVIOR_AOE or 32
local TARGET_CREEP = ABILITY_TARGET_TYPE_CREEP or 2
-- Hero ability slots read (basic spells and the ultimate are 0-5; a few heroes have more before the talents).
local MAX_SLOT = 9
local SPELL_BLOCK_MODIFIER = "modifier_roshan_spell_block"

local function HasFlag(bitfield, flag)
	return type(bitfield) == "number" and bitfield / flag % 2 >= 1
end
local function ShortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
local function DamageTypeName(damageType)
	if damageType == (DAMAGE_TYPE_PURE or 4) then
		return "pure"
	elseif damageType == (DAMAGE_TYPE_PHYSICAL or 1) then
		return "physical"
	end
	return "magical"
end

-- One cast's damage: AbilityDamage, else the first special value of RoshanRules.DamageKeys that reads above 0 (game 104
-- fix 2: Lina's nukes keep theirs in "dragon_slave_damage" / "light_strike_array_damage", and spellDps stayed 66 with
-- or without her). The key is kept per spell name. Line (once per spell name): [SHy-ROSH] spell-damage spell=
-- key=<key|none> value=.
local damageKeyBySpell = {}
local function SpellDamage(ability, unit)
	local damage = ability:GetAbilityDamage() or 0
	if damage > 0 then
		return damage
	end
	local name = ability:GetName()
	local key = damageKeyBySpell[name]
	if key == nil then
		key = false
		for _, candidate in ipairs(RoshanRules.DamageKeys(name)) do
			if (ability:GetSpecialValueInt(candidate) or 0) > 0 then
				key = candidate
				break
			end
		end
		damageKeyBySpell[name] = key
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s spell-damage spell=%s key=%s value=%d",
				DotaTime(),
				ShortName(unit),
				name,
				key or "none",
				key and ability:GetSpecialValueInt(key) or 0
			)
		)
	end
	if not key then
		return 0
	end
	return ability:GetSpecialValueInt(key) or 0
end

-- A learned, active spell that can be aimed at an enemy (no self buffs, no heals), or an area spell aimed at the
-- ground, with what the rules need; nil otherwise. An area spell has no target team in the game data
-- (lina_light_strike_array: DOTA_ABILITY_BEHAVIOR_POINT | DOTA_ABILITY_BEHAVIOR_AOE and no AbilityUnitTargetTeam,
-- npc_dota_hero_lina.txt, d2vpkr), so the enemy-team check dropped it (game 104 fix 2).
local function SpellInfo(ability, unit)
	local ok, info = pcall(function()
		if
			ability == nil
			or ability:IsNull()
			or not ability:IsTrained()
			or ability:IsPassive()
			or ability:IsHidden()
			or ability:IsTalent()
		then
			return nil
		end
		local behavior = ability:GetBehavior()
		local targetTeam = ability:GetTargetTeam()
		if not HasFlag(targetTeam, TEAM_ENEMY) then
			local groundArea = (targetTeam == nil or targetTeam == 0)
				and (HasFlag(behavior, BEHAVIOR_POINT) or HasFlag(behavior, BEHAVIOR_AOE))
				and not HasFlag(behavior, BEHAVIOR_NO_TARGET)
			if not groundArea then
				return nil
			end
		end
		return {
			name = ability:GetName(),
			damage = SpellDamage(ability, unit),
			cooldown = ability:GetCooldown() or 0,
			damageType = DamageTypeName(ability:GetDamageType()),
			mana = ability:GetManaCost() or 0,
			ultimate = ability:IsUltimate() == true,
			channel = HasFlag(behavior, BEHAVIOR_CHANNELLED),
			unitTarget = HasFlag(behavior, BEHAVIOR_UNIT_TARGET),
			hitsCreeps = HasFlag(ability:GetTargetType(), TARGET_CREEP),
			ready = ability:IsFullyCastable() == true,
			castPoint = ability:GetCastPoint() or 0.3,
		}
	end)
	return ok and info or nil
end
local function ForEachSpell(unit, fn)
	for slot = 0, MAX_SLOT do
		local okSlot, ability = pcall(function()
			return unit:GetAbilityInSlot(slot)
		end)
		if okSlot and ability ~= nil then
			local info = SpellInfo(ability, unit)
			if info ~= nil then
				fn(info)
			end
		end
	end
end

-- The hero's spell damage per second on Roshan (RoshanRules.SpellDps): its learned damaging spells that are not
-- ultimates, each once per cooldown, after his resistances. The damage is the spell's AbilityDamage value, else a
-- special value (SpellDamage); a spell with neither (damage per second, other key names) reads 0 and is not counted.
-- Kept 2s per hero. Returns the HP per second (0: none).
function RoshanSpells.SpellDps(unit)
	if unit == nil or unit:IsNull() then
		return 0
	end
	local now = DotaTime()
	local cached = unit._roshSpellDps
	if cached ~= nil and now - cached.at < 2 and now >= cached.at then
		return cached.dps
	end
	local spells = {}
	ForEachSpell(unit, function(info)
		if not info.ultimate and info.damage > 0 then
			spells[#spells + 1] = info
		end
	end)
	local dps = RoshanRules.SpellDps(spells)
	unit._roshSpellDps = { at = now, dps = dps }
	return dps
end

-- The block's reads: the modifier, and Roshan's ability cooldown left (always nil now). Game 104 read the cooldown
-- -1.0 in all 16 reads, before and after pops, and the engine refuses the call: Roshan is not a teammate (live game 236,
-- t=2258: "'CDOTABaseAbility_BotScript::GetCooldownTimeRemaining' called on an ability that is not a teammate!" every
-- think of every bot at the pit, next to `spellblock-read abilityCd=n/a`). So only the modifier is read; the second
-- value stays for the callers (NoteRead, BlockUp, the log lines' abilityCd=n/a).
local function ReadBlock(roshan)
	return roshan:HasModifier(SPELL_BLOCK_MODIFIER) == true, nil
end

-- Per team: { at, roshan, ready, popper, popperId, electAt, popAt, backAt, popBot, popMana, popCost, popHero, popId,
-- popSpell, popFollowed, asks, noPopUntil, skipLogAt, resultLogged, freeLoggedAt, probeAt, bad, readsChange }.
-- backAt: when the block is back after the last pop (RoshanRules.SpellBlockBackAt; nil: up). readsChange: a read has shown the block going down (the modifier off, or his
-- cooldown above 0), so a modifier still on after a pop means the spell did not break it.
local blockState = {}
-- Notes whether a read can tell the block's state at all.
local function NoteRead(state, mod, cd)
	if not mod or (cd ~= nil and cd > 0) then
		state.readsChange = true
	end
end
-- The block is up: the modifier shows, his cooldown (when it reads) is not running, and no pop's timer runs.
local function BlockUp(state, mod, cd, now)
	return mod and not (cd ~= nil and cd > 0) and not (state.backAt ~= nil and now < state.backAt)
end

-- [SHy-ROSH] spellblock-read mod=yes|no abilityCd=<s|n/a> ready= back= roshHp= (#12, game 103 fix 7): when the
-- modifier shows, whether his ability's cooldown reads, and the pop timer's seconds left. Once per 5s per team.
local function Probe(bot, roshan, state, now)
	if now < (state.probeAt or -999) then
		return
	end
	state.probeAt = now + 5
	local mod, cd = ReadBlock(roshan)
	NoteRead(state, mod, cd)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s spellblock-read mod=%s abilityCd=%s ready=%s back=%s roshHp=%.2f",
			now,
			ShortName(bot),
			mod and "yes" or "no",
			cd ~= nil and string.format("%.1f", cd) or "n/a",
			BlockUp(state, mod, cd, now) and "yes" or "no",
			state.backAt ~= nil and now < state.backAt and string.format("%.1f", state.backAt - now) or "-",
			roshan:GetHealth() / math.max(1, roshan:GetMaxHealth())
		)
	)
end

-- The bots in Roshan mode near him, each with its spells that could pop the block (unit-target, can hit creeps).
local function Candidates(roshan, state)
	local candidates = {}
	for slot = 1, 5 do
		local ally = GetTeamMember(slot)
		if
			ally ~= nil
			and not ally:IsNull()
			and ally:IsAlive()
			and ally:IsBot()
			and not ally:IsIllusion()
			and ally:GetActiveMode() == BOT_MODE_ROSHAN
			and GetUnitToUnitDistance(ally, roshan) <= 1200
		then
			local mana = ally:GetMana()
			ForEachSpell(ally, function(info)
				if info.unitTarget and info.hitsCreeps and not state.bad[info.name] then
					candidates[#candidates + 1] = {
						id = ally:GetPlayerID(),
						name = info.name,
						mana = info.mana,
						cooldown = info.cooldown,
						ready = info.ready and mana >= info.mana,
						ultimate = info.ultimate,
						channel = info.channel,
						castPoint = info.castPoint,
					}
				end
			end)
		end
	end
	return candidates
end

-- The popper has a learned, ready single-target spell on an enemy other than the pop spell (its follow-up; game 106
-- fix A.7). Ultimates count (Viper Strike after a pop).
function RoshanSpells.HasOtherTargetSpell(unit, popName)
	local found = false
	local mana = unit:GetMana()
	ForEachSpell(unit, function(info)
		if info.unitTarget and info.name ~= popName and info.ready and mana >= (info.mana or 0) then
			found = true
		end
	end)
	return found
end

-- The pop's result, 1s after the order. Line: [SHy-ROSH] spellblock-result cast=yes|no|unknown popped=yes|no|unknown
-- spell= mod= abilityCd= back=. cast: the popper's mana went down by the spell's cost (RoshanRules.PopCast); no: the
-- timer is cleared (the block is still up) and the next pop is elected. popped: what the reads show (game 104: always
-- unknown, the modifier never read off); no (the reads have shown the block going down before, and it did not): that
-- spell is not picked again this game and the timer is cleared.
local function PopResult(roshan, state, now)
	state.resultLogged = true
	local mod, cd = ReadBlock(roshan)
	local manaNow = nil
	if state.popBot ~= nil and not state.popBot:IsNull() and state.popBot:IsAlive() then
		manaNow = state.popBot:GetMana()
	end
	local cast = RoshanRules.PopCast(state.popMana, manaNow, state.popCost)
	local popped = "unknown"
	if not mod or (cd ~= nil and cd > 0) then
		popped = "yes"
		if cd ~= nil and cd > 0 then
			state.backAt = now + cd
		end
	elseif state.readsChange then
		popped = "no"
		if state.popSpell ~= nil then
			state.bad[state.popSpell] = true
		end
	end
	if cast == "no" or popped == "no" then
		state.backAt = nil
	end
	-- A cast that did not go off: the next pop waits 2s, and a spell whose pop failed twice in a row is not picked again
	-- this game (the Roshan mode's attack order may keep overriding it).
	state.castFails = state.castFails or {}
	if cast == "no" and state.popSpell ~= nil then
		state.retryAt = now + 2
		state.castFails[state.popSpell] = (state.castFails[state.popSpell] or 0) + 1
		if state.castFails[state.popSpell] >= 2 then
			state.bad[state.popSpell] = true
		end
	elseif cast == "yes" and state.popSpell ~= nil then
		state.castFails[state.popSpell] = 0
	end
	NoteRead(state, mod, cd)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s spellblock-result cast=%s popped=%s spell=%s mod=%s abilityCd=%s back=%s",
			now,
			tostring(state.popHero),
			cast,
			popped,
			tostring(state.popSpell),
			mod and "yes" or "no",
			cd ~= nil and string.format("%.1f", cd) or "n/a",
			state.backAt ~= nil and string.format("%.1f", state.backAt - now) or "-"
		)
	)
end

-- A pop that was not made, once per NO_FOLLOW_HOLD seconds per team (about once per take). Line: [SHy-ROSH]
-- spellblock-skip why=no-follow|unused-pop hero= asks= roshHp=. no-follow: no bot but the popper asked about a single-target
-- cast on Roshan in the last RoshanRules.FOLLOW_ASK_SECONDS; unused-pop: nobody asked between the last pop and the
-- block's return.
RoshanSpells.NO_FOLLOW_HOLD = 60
local function SkipLog(state, bot, roshan, now, why)
	if now < (state.skipLogAt or -999) and state.skipLogWhy == why then
		return
	end
	state.skipLogAt, state.skipLogWhy = now + RoshanSpells.NO_FOLLOW_HOLD, why
	local asks = 0
	for _, at in pairs(state.asks or {}) do
		if now - at <= 15 then
			asks = asks + 1
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s spellblock-skip why=%s hero=%s asks=%d roshHp=%.2f",
			now,
			ShortName(bot),
			why,
			ShortName(bot),
			asks,
			roshan:GetHealth() / math.max(1, roshan:GetMaxHealth())
		)
	)
end

-- Roshan mode, in the pit, about to hit him. Returns true when this think was spent on the block (the pop, or its cast
-- still going). Lines: [SHy-ROSH] spellblock-pop hero= spell= mana= cd= back= (the pop), spellblock-result (PopResult).
function RoshanSpells.Think(bot, roshan)
	if roshan == nil or roshan:IsNull() or not roshan:CanBeSeen() then
		return false
	end
	local team, now = GetTeam(), DotaTime()
	local state = blockState[team]
	if state == nil then
		state = { bad = {} }
		blockState[team] = state
	end
	Probe(bot, roshan, state, now)
	if state.popAt ~= nil and not state.resultLogged and now - state.popAt >= 1 then
		PopResult(roshan, state, now)
	end
	if now < (bot._roshPopUntil or -999) and (bot:IsCastingAbility() or bot:IsUsingAbility()) then
		return true
	end
	local readMod, readCd = ReadBlock(roshan)
	NoteRead(state, readMod, readCd)
	local ready = BlockUp(state, readMod, readCd, now)
	state.at, state.roshan, state.ready = now, roshan, ready
	if not ready then
		return false
	end
	-- Only while Roshan is being hit (he has lost HP, or this bot is on him).
	if roshan:GetHealth() >= roshan:GetMaxHealth() and bot:GetAttackTarget() ~= roshan then
		return false
	end
	if state.electAt == nil or now - state.electAt >= 0.5 or now < state.electAt then
		state.electAt = now
		state.popper = RoshanRules.SpellBlockPopper(Candidates(roshan, state))
		state.popperId = state.popper ~= nil and state.popper.id or nil
	end
	local popper = state.popper
	if popper == nil or popper.id ~= bot:GetPlayerID() then
		return false
	end
	-- A pop whose result has not been read yet, or a retry after a cast that did not go off: wait.
	if state.popAt ~= nil and not state.resultLogged or now < (state.retryAt or -999) then
		return false
	end
	-- A pop only for a follow-up (RoshanRules.PopHasFollowUp, #12 game 105 fix A.5: Death Prophet popped every 15s and
	-- nobody cast a single-target spell on Roshan). A pop that no other bot asked about before the block was back stops
	-- the pops for NO_FOLLOW_HOLD seconds (the rest of the take).
	if state.popFollowed == false and state.backAt ~= nil and now >= state.backAt then
		state.popFollowed = nil
		state.noPopUntil = now + RoshanSpells.NO_FOLLOW_HOLD
		SkipLog(state, bot, roshan, now, "unused-pop")
	end
	if now < (state.noPopUntil or -999) then
		return false
	end
	-- The popper's own ask counts when it has a second single-target spell ready (game 106 fix A.7).
	local ownFollow = RoshanSpells.HasOtherTargetSpell(bot, popper.name)
	if not RoshanRules.PopHasFollowUp(state.asks, bot:GetPlayerID(), now, ownFollow) then
		SkipLog(state, bot, roshan, now, "no-follow")
		return false
	end
	local ability = bot:GetAbilityByName(popper.name)
	if ability == nil or not ability:IsFullyCastable() then
		return false
	end
	bot:Action_UseAbilityOnEntity(ability, roshan)
	state.popAt, state.resultLogged, state.popHero, state.popSpell = now, false, ShortName(bot), popper.name
	state.popId, state.popFollowed, state.popOwnFollow = bot:GetPlayerID(), false, ownFollow
	state.popBot, state.popMana, state.popCost = bot, bot:GetMana(), popper.mana or 0
	state.backAt = RoshanRules.SpellBlockBackAt(now, popper.castPoint)
	bot._roshPopUntil = now + (popper.castPoint or 0.3) + 0.5
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s spellblock-pop hero=%s spell=%s mana=%d cd=%.0f back=%.1f roshHp=%.2f own=%s",
			now,
			ShortName(bot),
			ShortName(bot),
			popper.name,
			popper.mana or 0,
			popper.cooldown or 0,
			state.backAt - now,
			roshan:GetHealth() / math.max(1, roshan:GetMaxHealth()),
			ownFollow and "yes" or "no"
		)
	)
	return true
end

-- Fu.CanCastOnTargetAdvanced on a unit with modifier_roshan_spell_block: true while a pop's timer says the block is
-- down (RoshanRules.SpellBlockCast: SPELL_BLOCK_HOLD after the pop order until the block is back), read by
-- RoshanSpells.Think within the last second. Otherwise false (the cast check refuses him, as before: with no pop, or
-- when no bot in the pit has a spell that can pop it). Line (once per pop, the first single-target cast check let
-- through): [SHy-ROSH] spellblock-free caster= sincePop= left=.
function RoshanSpells.BlockOpen(caster, unit)
	local now = DotaTime()
	-- The ask (RoshanRules.PopHasFollowUp, game 105 fix A.5): called only for a unit with Roshan's spell block, so a
	-- hero file asking here would cast a single-target spell on him. Noted before the checks below.
	local team = GetTeam()
	local state = blockState[team]
	if state == nil then
		state = { bad = {} }
		blockState[team] = state
	end
	if caster ~= nil and not caster:IsNull() then
		local id = caster:GetPlayerID()
		state.asks = state.asks or {}
		state.asks[id] = now
		-- The popper's own ask follows its pop when it had a second single-target spell (game 106 fix A.7), from
		-- SPELL_BLOCK_HOLD after the pop order (its own cast of the pop spell is before that).
		local own = id == state.popId
			and state.popOwnFollow == true
			and state.popAt ~= nil
			and now >= state.popAt + RoshanRules.SPELL_BLOCK_HOLD
		if state.popAt ~= nil and now >= state.popAt and (id ~= state.popId or own) then
			state.popFollowed = true
		end
	end
	if state.roshan == nil or unit ~= state.roshan then
		return false
	end
	if now - (state.at or -999) > 1 or now < (state.at or -999) then
		return false
	end
	local open = RoshanRules.SpellBlockCast({ now = now, popAt = state.popAt, backAt = state.backAt })
	if open and state.freeLoggedAt ~= state.popAt and caster ~= nil and not caster:IsNull() then
		state.freeLoggedAt = state.popAt
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s spellblock-free caster=%s sincePop=%.1f left=%.1f",
				now,
				ShortName(caster),
				ShortName(caster),
				now - (state.popAt or now),
				state.backAt - now
			)
		)
	end
	return open
end

return RoshanSpells
