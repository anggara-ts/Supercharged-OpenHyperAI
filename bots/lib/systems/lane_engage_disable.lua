-- Laning: one disable on the target of a wave-won engage (maintainer, game 171). The rules are in
-- lane_engage_disable_rules.lua (tests/test_lane_engage_disable_rules.lua); this is the API side, called from the running
-- engage in lane_wave_engage.lua before its attack order.
-- Game 171 (build fefdba7): 4 wave-won engages in 10 minutes, all attack only; the heroes' own spell logic casts on a
-- hero only outside laning mode (Fu.IsGoingOnSomeone).
-- [SHy-HARASS] t= <hero> engage-disable spell= target= mana= targetHp= dist= range= aim=unit|lead|held|chase|escape|escape-lead
--   shift= (centre to target; -1 for a unit-target spell)
--   once per cast order (mana: the bot's mana ratio before the cast)
-- [SHy-HARASS] t= <hero> engage-disable-skip why=mana|range|not-ready spell= target= mana= targetHp= dist=
--   once per engage, the first time a known spell is held back
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_engage_disable_rules")
local ShrapnelAim = require(GetScriptDirectory() .. "/lib/systems/sniper_shrapnel_aim")

local X = {}

-- Travel speed for a point spell's lead (Earth Spike's line: the hero file's own lead uses 1600); nil: no travel.
local POINT_SPEED = { lion_impale = 1600 }
-- Delayed area spells aimed by their own shared aim (maintainer, live game 187, 10:00: "sniper throw sharpnel behind
-- enemy escape path, not in front of it so it missed"): the lead above is the cast point only, but Shrapnel first hits
-- after its damage delay (1.2 s in the game files), so a fleeing target walked out of it
-- (`engage-disable spell=sniper_shrapnel target=sniper targetHp=0.09 dist=977`). Now it goes where every Sniper
-- Shrapnel on a hero goes (sniper_shrapnel_aim.lua: held, chase or escape side).
local SHARED_AIM = { sniper_shrapnel = ShrapnelAim.Spot }

local function shortName(unit)
	return (string.gsub(unit:GetUnitName() or "", "npc_dota_hero_", ""))
end

local function findDisable(bot)
	for _, name in ipairs(Rules.ORDER) do
		local ability = bot:GetAbilityByName(name)
		if ability ~= nil and not ability:IsNull() and ability:GetLevel() > 0 then
			return name, ability
		end
	end
	return nil, nil
end

-- engage: the running engage (lane_wave_engage.lua's bot._waveEngage). Returns true when it ordered the cast this
-- think, or a cast it ordered is still winding up (the engage gives no attack order then).
function X.Think(bot, engage, target)
	local now = DotaTime()
	if engage.disableHoldUntil ~= nil then
		if now < engage.disableHoldUntil and (bot:IsCastingAbility() or now < engage.disableAt + 0.1) then
			return true
		end
		engage.disableHoldUntil = nil
	end
	if engage.disableTried or engage.disableNone then
		return false
	end
	local name, ability = findDisable(bot)
	if name == nil then
		engage.disableNone = true
		return false
	end
	local spell = Rules.DISABLES[name]
	local dist = GetUnitToUnitDistance(bot, target)
	local range = ability:GetCastRange()
	local why = Rules.Block({
		known = true,
		castable = ability:IsFullyCastable(),
		mana = bot:GetMana(),
		maxMana = bot:GetMaxMana(),
		cost = ability:GetManaCost(),
		targetHp = Fu.GetHP(target),
		dist = dist,
		range = range,
		tried = false,
	})
	if why ~= nil then
		if not engage.disableSkipLogged then
			engage.disableSkipLogged = true
			print(
				string.format(
					"[SHy-HARASS] t=%.0f %s engage-disable-skip why=%s spell=%s target=%s mana=%.2f targetHp=%.2f dist=%d",
					now,
					shortName(bot),
					why,
					name,
					shortName(target),
					Fu.GetMP(bot),
					Fu.GetHP(target),
					dist
				)
			)
		end
		return false
	end
	local castPoint = ability:GetCastPoint()
	local aim, shift = "unit", -1
	if spell.cast == "unit" then
		bot:Action_UseAbilityOnEntity(ability, target)
	elseif SHARED_AIM[name] ~= nil then
		local spot
		spot, aim, shift = SHARED_AIM[name](bot, ability, target, range)
		bot:Action_UseAbilityOnLocation(ability, spot)
	else
		local lead = Rules.Lead(castPoint, dist, POINT_SPEED[name])
		bot:Action_UseAbilityOnLocation(ability, target:GetExtrapolatedLocation(lead))
		aim = "lead"
	end
	engage.disableTried = true
	engage.disableAt = now
	engage.disableHoldUntil = now + castPoint + Rules.CAST_HOLD_PAD
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s engage-disable spell=%s target=%s mana=%.2f targetHp=%.2f dist=%d range=%d aim=%s shift=%d",
			now,
			shortName(bot),
			name,
			shortName(target),
			Fu.GetMP(bot),
			Fu.GetHP(target),
			dist,
			range,
			aim,
			shift
		)
	)
	return true
end

return X
