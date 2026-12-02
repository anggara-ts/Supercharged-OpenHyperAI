-- Shared bot system: spells on Roshan (#12, game 103). Reads the bot API; the pure rules are in roshan_rules.lua
-- (RoshanRules.SpellDps, RoshanRules.SpellBlockPopper).
--   RoshanSpells.SpellDps(unit): a hero's spell damage per second on Roshan, for the take's group fit.
--   RoshanSpells.Think(bot, roshan): Roshan mode, in the pit: the spell block probe, and one bot pops the block.
--   RoshanSpells.HoldCast(caster, unit): Fu.CanCastOnTargetAdvanced's hold while another bot pops the block.
-- It does not require func_utils: bots/lib/general_utils/combat.lua (part of Fu) requires this file.
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")

local RoshanSpells = {}

-- Bot API ability bit fields (Dota's DOTA_UNIT_TARGET_TEAM_ENEMY 2, DOTA_ABILITY_BEHAVIOR_UNIT_TARGET 8,
-- DOTA_ABILITY_BEHAVIOR_CHANNELLED 128, DOTA_UNIT_TARGET_CREEP 2), the engine's constants when it has them.
local TEAM_ENEMY = ABILITY_TARGET_TEAM_ENEMY or 2
local BEHAVIOR_UNIT_TARGET = ABILITY_BEHAVIOR_UNIT_TARGET or 8
local BEHAVIOR_CHANNELLED = ABILITY_BEHAVIOR_CHANNELLED or 128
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

-- A learned, active spell that can be aimed at an enemy (no self buffs, no heals), with what the rules need; nil
-- otherwise.
local function SpellInfo(ability)
	local ok, info = pcall(function()
		if
			ability == nil
			or ability:IsNull()
			or not ability:IsTrained()
			or ability:IsPassive()
			or ability:IsHidden()
			or ability:IsTalent()
			or not HasFlag(ability:GetTargetTeam(), TEAM_ENEMY)
		then
			return nil
		end
		local behavior = ability:GetBehavior()
		-- Most spells keep their damage in the "damage" special value (88 hero-file reads against 48 of
		-- GetAbilityDamage), not in AbilityDamage: read that when AbilityDamage is 0.
		local damage = ability:GetAbilityDamage() or 0
		if damage <= 0 then
			damage = ability:GetSpecialValueInt("damage") or 0
		end
		return {
			name = ability:GetName(),
			damage = damage,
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
			local info = SpellInfo(ability)
			if info ~= nil then
				fn(info)
			end
		end
	end
end

-- The hero's spell damage per second on Roshan (RoshanRules.SpellDps): its learned damaging spells that are not
-- ultimates, each once per cooldown, after his resistances. The damage is the spell's AbilityDamage value, else its
-- "damage" special value; a spell with neither (damage per second, other key names) reads 0 and is not counted.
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

-- The spell block: ready (the modifier shows and the ability's cooldown, when it reads, is not running), the modifier,
-- and the ability's cooldown left (nil when Roshan's ability handle or its cooldown does not read).
local function ReadBlock(roshan)
	local mod = roshan:HasModifier(SPELL_BLOCK_MODIFIER) == true
	local okCd, cd = pcall(function()
		local ability = roshan:GetAbilityByName("roshan_spell_block")
		if ability == nil then
			return nil
		end
		return ability:GetCooldownTimeRemaining()
	end)
	if not okCd or type(cd) ~= "number" then
		cd = nil
	end
	return mod and not (cd ~= nil and cd > 0), mod, cd
end

-- Per team: { at, roshan, ready, popper, popperId, electAt, popAt, nextPopAt, popHero, popSpell, resultLogged,
-- probeAt, bad, readsChange }. readsChange: a read has shown the block going down (the modifier off, or his
-- cooldown above 0), so a modifier still on after a pop means the spell did not break it.
local blockState = {}
-- Notes whether a read can tell the block's state at all.
local function NoteRead(state, mod, cd)
	if not mod or (cd ~= nil and cd > 0) then
		state.readsChange = true
	end
end

-- [SHy-ROSH] spellblock-read mod=yes|no abilityCd=<s|n/a> ready= roshHp= (#12, game 103 fix 7): when the modifier
-- shows, and whether his ability's cooldown reads. Once per 5s per team.
local function Probe(bot, roshan, state, now)
	if now < (state.probeAt or -999) then
		return
	end
	state.probeAt = now + 5
	local ready, mod, cd = ReadBlock(roshan)
	NoteRead(state, mod, cd)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s spellblock-read mod=%s abilityCd=%s ready=%s roshHp=%.2f",
			now,
			ShortName(bot),
			mod and "yes" or "no",
			cd ~= nil and string.format("%.1f", cd) or "n/a",
			ready and "yes" or "no",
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

-- Roshan mode, in the pit, about to hit him. Returns true when this think was spent on the block (the pop, or its cast
-- still going). Lines: [SHy-ROSH] spellblock-pop hero= spell= mana= cd= (the pop), spellblock-result
-- popped=yes|no|unknown (1s later: the modifier and the cooldown again; a spell that did not pop it is not picked again
-- this game; unknown waits 15s).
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
		state.resultLogged = true
		local _, mod, cd = ReadBlock(roshan)
		-- yes: the read shows the block down. no: still up, and reads have shown it going down before (that spell
		-- is not picked again). unknown: the modifier never read off and his cooldown does not read, so the next pop
		-- waits out the block's 15s cooldown (npc_abilities roshan_spell_block AbilityCooldown 15.0).
		local popped = "unknown"
		if not mod or (cd ~= nil and cd > 0) then
			popped = "yes"
		elseif state.readsChange then
			popped = "no"
			if state.popSpell ~= nil then
				state.bad[state.popSpell] = true
			end
		else
			state.nextPopAt = state.popAt + 15
		end
		NoteRead(state, mod, cd)
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s spellblock-result popped=%s spell=%s mod=%s abilityCd=%s",
				now,
				tostring(state.popHero),
				popped,
				tostring(state.popSpell),
				mod and "yes" or "no",
				cd ~= nil and string.format("%.1f", cd) or "n/a"
			)
		)
	end
	if now < (bot._roshPopUntil or -999) and (bot:IsCastingAbility() or bot:IsUsingAbility()) then
		return true
	end
	local ready, readMod, readCd = ReadBlock(roshan)
	NoteRead(state, readMod, readCd)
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
	if state.popAt ~= nil and now >= state.popAt and now < (state.nextPopAt or state.popAt + 3) then
		return false
	end
	local ability = bot:GetAbilityByName(popper.name)
	if ability == nil or not ability:IsFullyCastable() then
		return false
	end
	bot:Action_UseAbilityOnEntity(ability, roshan)
	state.popAt, state.resultLogged, state.popHero, state.popSpell = now, false, ShortName(bot), popper.name
	state.nextPopAt = now + 3
	bot._roshPopUntil = now + (popper.castPoint or 0.3) + 0.5
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s spellblock-pop hero=%s spell=%s mana=%d cd=%.0f roshHp=%.2f",
			now,
			ShortName(bot),
			ShortName(bot),
			popper.name,
			popper.mana or 0,
			popper.cooldown or 0,
			roshan:GetHealth() / math.max(1, roshan:GetMaxHealth())
		)
	)
	return true
end

-- Fu.CanCastOnTargetAdvanced: hold a single-target spell on Roshan while the block reads ready and another bot is
-- the one to pop it, and for 1s after the pop (RoshanSpells.Think read the state within the last second).
function RoshanSpells.HoldCast(caster, unit)
	local state = blockState[GetTeam()]
	if state == nil or state.roshan == nil then
		return false
	end
	local now = DotaTime()
	if now - (state.at or -999) > 1 or unit ~= state.roshan then
		return false
	end
	if caster ~= nil and state.popperId ~= nil and caster:GetPlayerID() == state.popperId then
		return false
	end
	if state.ready then
		return true
	end
	return state.popAt ~= nil and now - state.popAt <= 1 and now >= state.popAt
end

return RoshanSpells
