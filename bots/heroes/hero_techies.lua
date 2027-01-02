-- Techies: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local ChargeTracker = require(GetScriptDirectory() .. "/lib/systems/charge_tracker")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local Techies = require(GetScriptDirectory() .. "/lib/hero/techies")
local TazerRules = require(GetScriptDirectory() .. "/lib/systems/techies_tazer_rules")
local MineRules = require(GetScriptDirectory() .. "/lib/systems/techies_mine_rules")
local BlastRules = require(GetScriptDirectory() .. "/lib/systems/techies_blast_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
-- Level 10: +1 Proximity Mines max charges (3 -> 4, special_bonus_unique_techies_6, game files) over +150 mana
-- (maintainer, live game 5282e6b: "game changing ... improve techies combo"). { left, right }: the first number is the
-- talent listed second in the hero KV (the log of that game: t10 { 10, 0 } learned special_bonus_mp_150).
local tTalentTreeList = { ["t25"] = { 10, 0 }, ["t20"] = { 10, 0 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } }
-- 1 Sticky Bomb, 2 Reactive Tazer, 3 Blast Off, 6 Proximity Mines (ultimate). Entries skip
-- talent levels (talent picks are unchanged); ultimate points stay at levels 6, 12 and 17.
-- One point in each at levels 1-3, then Sticky Bomb maxed first (level 7), Blast Off next
-- (level 11), Reactive Tazer last (level 16). Was Blast Off first, then Sticky Bomb.
local tAllAbilityBuildList = { { 1, 2, 3, 1, 1, 6, 1, 3, 3, 3, 6, 2, 2, 2, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Maintainer override of the Stratz data (#376, 2026-12-07: "techies item build is not suitable for our aggressive
-- techies"): every position buys Magic Wand -> Boots of Speed -> Soul Ring -> Arcane Boots (the Arcane Boots finish
-- the Boots already bought, so he is not bootless while saving for Soul Ring), no Tranquil Boots (any 20+ damage
-- breaks their regen for 13 s, and he is in fights most of the time). Datafeed: Soul Ring (id 178) 170 mana for
-- 170 HP, Arcane Boots (id 180) +150 mana and a 150-mana replenish for allies. tools/item-builds/pins.json keeps
-- these lists (keep: true), so generate.js does not rewrite them or put Tranquil Boots back.
-- Second maintainer call (2026-12-07): "replace aether lens with kaya -> yasha and kaya. buy shard before scepter":
-- Kaya (datafeed item id 259), then Yasha and Kaya (277) built from it, then Aghanim's Shard (609) before the first
-- Aghanim's Scepter (108); no Aether Lens.
-- Stratz 7.42, week of 19 Nov 2026: pos 4, 104,791 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_boots",
	"item_soul_ring",
	"item_arcane_boots",
	"item_kaya",
	"item_yasha_and_kaya",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_octarine_core",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_glimmer_cape",
	"item_wind_waker",
	"item_meteor_hammer",
	"item_moon_shard",
	"item_travel_boots_2", -- #114: Boots of Travel are upgraded (maintainer, game 204)
}
-- Stratz 7.42, week of 19 Nov 2026: pos 5, 81,263 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_boots",
	"item_soul_ring",
	"item_arcane_boots",
	"item_kaya",
	"item_yasha_and_kaya",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_sheepstick",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_wind_waker",
	"item_ethereal_blade",
	"item_moon_shard",
	"item_travel_boots_2", -- #114: Boots of Travel are upgraded (maintainer, game 204)
}
-- Stratz 7.42, week of 19 Nov 2026: pos 3, 2,798 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_boots",
	"item_soul_ring",
	"item_arcane_boots",
	"item_kaya",
	"item_yasha_and_kaya",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_octarine_core",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_force_staff",
	"item_wind_waker",
	"item_meteor_hammer",
	"item_moon_shard",
	"item_travel_boots_2", -- #114: Boots of Travel are upgraded (maintainer, game 204)
}
-- Stratz 7.42, week of 19 Nov 2026: pos 1 has 851 matches, built from pos 2 (11,112) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_magic_stick",
	"item_magic_wand",
	"item_boots",
	"item_soul_ring",
	"item_arcane_boots",
	"item_kaya",
	"item_yasha_and_kaya",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_sheepstick",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_black_king_bar",
	"item_wind_waker",
	"item_force_staff",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 2, 11,112 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_magic_stick",
	"item_magic_wand",
	"item_boots",
	"item_soul_ring",
	"item_arcane_boots",
	"item_kaya",
	"item_yasha_and_kaya",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_sheepstick",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_black_king_bar",
	"item_wind_waker",
	"item_force_staff",
	"item_moon_shard",
	"item_travel_boots_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(minion)
	Minion.MinionThink(minion)
end
local stickyBombAbility = SafeAbility(bot:GetAbilityByName("techies_sticky_bomb"), "techies_sticky_bomb", "techies")
local reactiveTazerAbility =
	SafeAbility(bot:GetAbilityByName("techies_reactive_tazer"), "techies_reactive_tazer", "techies")
local tazerStopAbility =
	SafeAbility(bot:GetAbilityByName("techies_reactive_tazer_stop"), "techies_reactive_tazer_stop", "techies")
local blastOffAbility = SafeAbility(bot:GetAbilityByName("techies_suicide"), "techies_suicide", "techies")
local minefieldSignAbility =
	SafeAbility(bot:GetAbilityByName("techies_minefield_sign"), "techies_minefield_sign", "techies")
local proximityMinesAbility = SafeAbility(bot:GetAbilityByName("techies_land_mines"), "techies_land_mines", "techies")
local mad = SafeAbility(
	bot:GetAbilityByName("techies_mutually_assured_destruction"),
	"techies_mutually_assured_destruction",
	"techies"
)
local madStop = SafeAbility(bot:GetAbilityByName("techies_focused_detonate"), "techies_focused_detonate", "techies")
local stickyBombDesire, stickyBombLocation
local tazerDesire, tazerTarget
local blastOffDesire, blastOffLocation, blastOffWhy
local minefieldSignDesire, minefieldSignLocation
local plantDesire, plantLocation
local botTarget, mineDamage, twoMinesDamage
local isEngaging
local isRetreating
local isAttacking
local hpRatio
-- M.A.D. (7.41 patch notes): a passive innate. Aghanim's Shard adds an active part: plant an
-- invisible barrel (450 range, 30s cooldown, 1s cast point, 200 HP), then detonate it with a
-- sub-ability; detonated, it turns visible and immortal and explodes 1.5s later. Only one planted
-- barrel at a time. The in-game names of the plant and detonate abilities are not in Valve's data,
-- so they are found at runtime among his abilities: the plant is a non-passive, point or AoE
-- targeted M.A.D. ability; the detonate is a no-target one ("detonate" in its name preferred;
-- not Sticky Bomb's). With Shard, every candidate is logged once (name, behavior, passive, hidden),
-- so the next game shows the real names.
-- Behavior bits (Valve: no target 4, point 16, AoE 32); the named constants may be missing.
local BEH_NO_TARGET = ABILITY_BEHAVIOR_NO_TARGET or DOTA_ABILITY_BEHAVIOR_NO_TARGET or 4
local BEH_POINT = ABILITY_BEHAVIOR_POINT or DOTA_ABILITY_BEHAVIOR_POINT or 16
local BEH_AOE = ABILITY_BEHAVIOR_AOE or DOTA_ABILITY_BEHAVIOR_AOE or 32
local function MadCandidates()
	local list = {}
	for slot = 0, 30 do
		local ability = bot:GetAbilityInSlot(slot)
		if ability ~= nil and not ability:IsNull() then
			local name = ability:GetName()
			if
				string.find(name, "techies", 1, true)
				and (string.find(name, "mutually", 1, true) or string.find(name, "detonate", 1, true) or string.find(
					name,
					"barrel",
					1,
					true
				) or string.find(name, "_mad", 1, true))
				and not string.find(name, "sticky", 1, true)
			then
				list[#list + 1] = ability
			end
		end
	end
	return list
end
local function Behavior(ability)
	local ok, value = pcall(function()
		return ability:GetBehavior()
	end)
	return ok and value or 0
end
-- Logged whenever the set of M.A.D. abilities (and their castable/hidden state) changes, with or
-- without the Shard buff: game 017, Techies had the barrel unlocked but HasAghanimsShard (the
-- modifier_item_aghanims_shard buff) never let this run, so nothing was logged or planted.
local function LogMadCandidates(list)
	local sig = {}
	for _, ability in ipairs(list) do
		sig[#sig + 1] = ability:GetName() .. (ability:IsHidden() and "h" or "") .. (ability:IsTrained() and "t" or "")
	end
	local key = table.concat(sig, ",")
	if key == bot._madNamesLogged then
		return
	end
	bot._madNamesLogged = key
	local parts = {}
	for _, ability in ipairs(list) do
		local ok, passive = pcall(function()
			return ability:IsPassive()
		end)
		parts[#parts + 1] = string.format(
			"%s(beh=%s passive=%s hidden=%s castable=%s)",
			ability:GetName(),
			tostring(Behavior(ability)),
			tostring(ok and passive),
			tostring(ability:IsHidden()),
			tostring(ability:IsFullyCastable())
		)
	end
	pcall(print, string.format("[SHy-TECHIES] t=%.0f mad-abilities %s", DotaTime(), table.concat(parts, " ")))
end
-- The planted barrel is the unit npc_dota_techies_remote_mine (Liquipedia, M.A.D. page). Logged
-- when one of ours appears and when it is gone, to confirm a plant and a detonation in game.
function X.WatchBarrel()
	-- npc_dota_techies_remote_mine also matches his Sticky Bombs (game 018: 61 seen/gone pairs
	-- from 0:33, before the Shard). Only watch for 6s after a plant order.
	if bot._madPlantAt == nil or DotaTime() - bot._madPlantAt > 6 then
		return
	end
	local found = nil
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		if unit ~= nil and not unit:IsNull() and unit:GetUnitName() == "npc_dota_techies_remote_mine" then
			found = unit
			break
		end
	end
	if found ~= nil and not bot._barrelSeen then
		bot._barrelSeen = true
		local location = found:GetLocation()
		pcall(
			print,
			string.format("[SHy-TECHIES] t=%.0f mad-barrel seen at=%.0f,%.0f", DotaTime(), location.x, location.y)
		)
	elseif found == nil and bot._barrelSeen then
		bot._barrelSeen = false
		pcall(print, string.format("[SHy-TECHIES] t=%.0f mad-barrel gone", DotaTime()))
	end
end
-- The barrel plant ability, or nil (no Shard, or not found / not castable). Game 018 at 25:12
-- (Shard bought): techies_mutually_assured_destruction itself turned active (behavior 48 = point
-- + AoE, not passive, not hidden, castable). No IsTrained check: an innate has no skill points.
function X.MadPlant()
	local list = MadCandidates()
	for _, ability in ipairs(list) do
		local ok, passive = pcall(function()
			return ability:IsPassive()
		end)
		local behavior = Behavior(ability)
		local targeted = Fu.CheckBitfieldFlag(behavior, BEH_POINT) or Fu.CheckBitfieldFlag(behavior, BEH_AOE)
		if
			not (ok and passive)
			and not ability:IsHidden()
			and targeted
			and not string.find(ability:GetName(), "detonate", 1, true)
			and ability:IsFullyCastable()
		then
			return ability
		end
	end
	return nil
end
-- The detonate sub-ability (no target), or nil. A "detonate" name first, then any castable
-- no-target, non-passive M.A.D. ability (the plant is point targeted, so it never matches).
function X.MadDetonate()
	local fallback = nil
	for _, ability in ipairs(MadCandidates()) do
		-- Not hidden: techies_focused_detonate shows once a barrel is down (game 018: every
		-- mad-detonate came after a plant). Ordering it while hidden could cut the plant cast short.
		if not ability:IsHidden() and ability:IsFullyCastable() then
			local ok, passive = pcall(function()
				return ability:IsPassive()
			end)
			local behavior = Behavior(ability)
			local noTarget = Fu.CheckBitfieldFlag(behavior, BEH_NO_TARGET)
				and not Fu.CheckBitfieldFlag(behavior, BEH_POINT)
			if not (ok and passive) and noTarget then
				if string.find(ability:GetName(), "detonate", 1, true) then
					return ability
				end
				fallback = fallback or ability
			end
		end
	end
	return fallback
end
-- Plant M.A.D. and detonate it right away. The barrel counts as out only until the planned
-- detonate time + 2s: a plant that never landed (interrupted) used to block the next one for
-- 45s (game 018: three Blast Off combos without M.A.D. for that reason).
-- The plant hold: no other spell (or item) order until M.A.D. is on cooldown or the hold ends.
function X.MadHoldActive()
	if DotaTime() >= (bot._madHoldUntil or -999) then
		return false
	end
	local plantAbility = bot:GetAbilityByName("techies_mutually_assured_destruction")
	if plantAbility ~= nil and plantAbility:GetCooldownTimeRemaining() > 0 then
		bot._madHoldUntil = nil
		return false
	end
	return true
end
function X.PlantMad(plant, loc, tag)
	local castPoint = math.max(0.3, plant:GetCastPoint())
	-- Always inside cast range, so the order is a cast and not a walk first (game 021: all 7
	-- failed plants had M.A.D. off cooldown, never cast; a walk-in leaves time for other orders).
	local range = plant:GetCastRange()
	if range == nil or range < 100 then
		range = 450
	end
	if GetUnitToLocationDistance(bot, loc) > range - 20 then
		loc = Fu.Utils.GetOffsetLocationTowardsTargetLocation(bot:GetLocation(), loc, range - 40)
	end
	bot._madLoc = loc
	bot._madDetonateAt = DotaTime() + castPoint + 0.15
	-- 4s after the planned detonate: game 019, plants into a spot beyond cast range (he walks in
	-- first) showed the barrel 2-3s after the order, past the old 2s window.
	bot._madUntil = bot._madDetonateAt + 4
	bot._madPlantAt = DotaTime()
	-- No other spell order until the plant is cast: game 019, 8 of 15 plants failed because the
	-- next think sent Sticky Bomb, the Tazer, a mine or Blast Off and cut the cast short (43:01:
	-- post-blast plant and post-blast Sticky in the same second).
	-- Held until M.A.D. is on cooldown (the plant was cast) or 1.2s pass; see MadHoldActive.
	bot._madHoldUntil = DotaTime() + math.max(castPoint + 0.25, 1.2)
	X.LogTechies("mad-plant " .. plant:GetName() .. (tag and (" " .. tag) or ""), 0, loc)
	bot:Action_UseAbilityOnLocation(plant, loc)
end
-- Landing from Blast Off: M.A.D. right after the mines, before Sticky Bomb, once per Blast Off.
-- Aimed at the stunned enemy hero by the landing spot (or where the nearest one is heading). No
-- "recently hit" rule here: right after landing he is almost always being hit.
function X.ConsiderPostBlastMad()
	if bot._blastAt == nil or bot._madBlastAt == bot._blastAt then
		return nil, nil
	end
	local since = DotaTime() - bot._blastAt
	if since < 1.75 or since > 6 then
		return nil, nil
	end
	if bot._madLoc ~= nil and DotaTime() < (bot._madUntil or 0) or X.MadDetonate() ~= nil then
		return nil, nil
	end
	local plant = X.MadPlant()
	if plant == nil then
		return nil, nil
	end
	local range = plant:GetCastRange()
	if range == nil or range < 100 then
		range = 450
	end
	range = Fu.GetProperCastRange(false, bot, range)
	local best, bestScore = nil, math.huge
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, range + 250, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local dist = GetUnitToUnitDistance(bot, enemy)
			-- A disabled one first (the Blast Off stun), then the nearest.
			local score = dist - (Fu.IsDisabled(enemy) and 10000 or 0)
			if score < bestScore then
				best, bestScore = enemy, score
			end
		end
	end
	if best == nil then
		return nil, nil
	end
	local loc = best:GetLocation()
	if not Fu.IsDisabled(best) then
		loc = best:GetExtrapolatedLocation(math.max(0.3, plant:GetCastPoint()) + 0.3)
	end
	if GetUnitToLocationDistance(bot, loc) > range then
		loc = Fu.Utils.GetOffsetLocationTowardsTargetLocation(bot:GetLocation(), loc, range - 40)
	end
	return plant, loc
end
-- A log helper's error, printed once per helper as [SHy-ERROR] (the helpers run in a pcall: a log must not stop his
-- spells).
function X.ReportLogError(name, ok, err)
	if ok then
		return
	end
	bot._logErrSeen = bot._logErrSeen or {}
	if not bot._logErrSeen[name] then
		bot._logErrSeen[name] = true
		pcall(print, string.format("[SHy-ERROR] t=%.0f techies %s: %s", DotaTime(), name, tostring(err)))
	end
end
-- [SHy-TECHIES] escape-not-cast: an escape Blast Off still off cooldown 1.6 s after the order, with what stopped it
-- (BlastRules.EscapeMissWhy; game 138: 5 lines with stun/hex/silence false and nothing else). Nothing when the check is
-- stale (dead, or a respawn long after the order: game 138 t=2280), after a death since the order (a buyback: game 276
-- t=3078), or while Blast Off is in its cast point (game 294 t=1525).
function X.LogEscapeNotCast()
	local age = DotaTime() - (bot._escapeBlastAt or DotaTime())
	local activeName = nil
	local active = bot:GetCurrentActiveAbility()
	if active ~= nil and not active:IsNull() then
		activeName = active:GetName()
	end
	local loc = bot._escapeBlastLoc
	local dist = loc ~= nil and GetUnitToLocationDistance(bot, loc) or 0
	local range = blastOffAbility:GetCastRange() or 0
	local act = bot:GetCurrentActionType()
	local deaths = X.DeathCount()
	local why = BlastRules.EscapeMissWhy({
		alive = bot:IsAlive(),
		died = deaths ~= nil and bot._escapeBlastDeaths ~= nil and deaths > bot._escapeBlastDeaths,
		casting = blastOffAbility:IsInAbilityPhase() or activeName == "techies_suicide",
		age = age,
		mana = bot:GetMana(),
		cost = blastOffAbility:GetManaCost(),
		disabled = bot:IsStunned() or bot:IsHexed() or bot:IsSilenced(),
		otherCast = activeName ~= nil and activeName ~= "techies_suicide" and activeName or nil,
		dist = dist,
		range = range,
		rooted = bot:IsRooted(),
		moving = act == BOT_ACTION_TYPE_MOVE_TO
			or act == BOT_ACTION_TYPE_MOVE_TO_DIRECTLY
			or act == BOT_ACTION_TYPE_ATTACK
			or act == BOT_ACTION_TYPE_ATTACKMOVE,
	})
	if why == nil then
		return
	end
	print(
		string.format(
			"[SHy-TECHIES] t=%.0f techies escape-not-cast why=%s age=%.1f cd=%.1f mp=%d cost=%d dist=%d range=%d active=%s queue=%d stun=%s hex=%s silence=%s rooted=%s mode=%d act=%d hp=%.2f",
			DotaTime(),
			why,
			age,
			blastOffAbility:GetCooldownTimeRemaining(),
			math.floor(bot:GetMana()),
			blastOffAbility:GetManaCost(),
			math.floor(dist),
			range,
			activeName or "-",
			bot:NumQueuedActions(),
			tostring(bot:IsStunned()),
			tostring(bot:IsHexed()),
			tostring(bot:IsSilenced()),
			tostring(bot:IsRooted()),
			bot:GetActiveMode(),
			act,
			Fu.GetHP(bot)
		)
	)
end
-- Blast Off ordered and never cast (game 246, #376): the watch behind `[SHy-TECHIES] t= techies blast-not-cast`. Log
-- only: nothing is decided on it. It runs from each Blast Off order until the cooldown runs (cast: no line) or the
-- order is no longer his (BlastRules.NotCastWhy), one sample per spell think, before the gate that skips this script
-- while an order is queued.
-- While it runs, every order our own scripts give him is noted with the script line it came from and whether the
-- Blast Off order was still his at that moment: the bot API's order functions are wrapped on his own handle for those
-- few seconds (X.HookOrders) and put back when the watch ends. An order of one of Valve's own mode Thinks (attack for
-- a hero without our attack mode, retreat, evasive maneuvers) never passes through Lua, so a lost order with none of
-- ours noted while it was his reads lua=none.
-- The script line: error() puts the position of the function at a call level in front of its message. Level 5 here:
-- the pcall below, this function, the wrapper's pcall, the wrapper, then the line that gave the order (a level or two
-- further when that line is itself inside a pcall). The game's sandbox has no debug.traceback;
-- global_overrides.lua getStackTrace falls back to the same.
function X.NoteLuaOrder(name)
	local w = bot._blastWatch
	if w == nil or w.lua == nil or #w.lua >= 8 then
		return
	end
	-- Was the Blast Off order still his when this one was given? In the frame of the Blast Off order itself it was (the
	-- watch starts right behind that order; the queue count may not show it yet).
	local now = DotaTime()
	local pending = now == w.at
		or BlastRules.OrderIsHis({
			inPhase = blastOffAbility:IsInAbilityPhase(),
			queued = bot:NumQueuedActions(),
			delaying = bot:GetCurrentActionType() == BOT_ACTION_TYPE_DELAY,
		})
	local where = nil
	for level = 5, 7 do
		local _, pos = pcall(error, "", level)
		where = BlastRules.ScriptPosition(pos)
		if where ~= nil then
			break
		end
	end
	w.lua[#w.lua + 1] = { name = name, where = where or "?", t = now, pending = pending }
end
function X.HookOrders(w)
	w.lua = {}
	w.hooked = {}
	w.watched = false
	-- A field set on a table is found before its class's method. Any other kind of handle: nothing is wrapped, and
	-- the line reads lua=?.
	if type(bot) ~= "table" then
		return
	end
	for _, name in ipairs(BlastRules.REPLACING_ORDERS) do
		local original = bot[name]
		if type(original) == "function" then
			-- The note is in a pcall: an error in it must not cost him the order.
			local wrapper = function(self, ...)
				pcall(X.NoteLuaOrder, name)
				return original(self, ...)
			end
			w.hooked[name] = { had = rawget(bot, name), wrapper = wrapper }
			rawset(bot, name, wrapper)
			w.watched = true
		end
	end
end
function X.EndBlastWatch()
	local w = bot._blastWatch
	if w == nil then
		return
	end
	bot._blastWatch = nil
	for name, saved in pairs(w.hooked or {}) do
		-- Put back only what is still ours (a field somebody else set in the meantime stays).
		if rawget(bot, name) == saved.wrapper then
			rawset(bot, name, saved.had)
		end
	end
	w.hooked = nil
end
-- kind: the blast line's why= (fight, channel, save, initiate, chase, initiate-2, escape, last-stand).
function X.StartBlastWatch(kind, loc)
	X.EndBlastWatch()
	local now = DotaTime()
	local lost = bot._blastLost
	local range = blastOffAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 1000
	end
	local mode = bot:GetActiveMode()
	local w = {
		at = now,
		kind = kind or "?",
		loc = loc,
		range = range,
		dist0 = loc ~= nil and GetUnitToLocationDistance(bot, loc) or 0,
		mode0 = mode,
		modeLast = mode,
		lastAt = now,
		actLast = bot:GetCurrentActionType(),
		queueLast = bot:NumQueuedActions(),
		deathsAt = X.DeathCount(),
		orders = (lost ~= nil and now - lost.at <= BlastRules.REORDER_WINDOW) and lost.orders + 1 or 1,
	}
	bot._blastWatch = w
	X.HookOrders(w)
end
function X.WatchBlastOrder()
	local w = bot._blastWatch
	if w == nil then
		return
	end
	if blastOffAbility:GetCooldownTimeRemaining() > 0 then
		-- Cast.
		X.EndBlastWatch()
		return
	end
	local now = DotaTime()
	local inPhase = blastOffAbility:IsInAbilityPhase()
	local queued = bot:NumQueuedActions()
	local act = bot:GetCurrentActionType()
	local deaths = X.DeathCount()
	local sample = { stun = bot:IsStunned(), hex = bot:IsHexed(), silence = bot:IsSilenced(), root = bot:IsRooted() }
	local before = w.sample or {}
	local why = BlastRules.NotCastWhy({
		died = not bot:IsAlive() or (deaths ~= nil and w.deathsAt ~= nil and deaths > w.deathsAt),
		inPhase = inPhase,
		queued = queued,
		delaying = act == BOT_ACTION_TYPE_DELAY,
		age = now - w.at,
		disabled = sample.stun or sample.hex or sample.silence or before.stun or before.hex or before.silence,
		rooted = sample.root or before.root,
		mana = bot:GetMana(),
		cost = blastOffAbility:GetManaCost(),
	})
	if why == nil then
		-- Still his order: this think is the last one that saw it, and an order noted in an earlier frame did not
		-- remove it.
		if inPhase and w.phaseAt == nil then
			w.phaseAt = now
		end
		w.lastAt = now
		w.modeLast = bot:GetActiveMode()
		w.actLast = act
		w.queueLast = queued
		w.sample = sample
		w.lua = BlastRules.OrdersSince(w.lua, now)
		return
	end
	X.EndBlastWatch()
	bot._blastLost = { at = now, orders = w.orders }
	X.LogBlastNotCast(w, why, now, sample, queued, act)
end
-- One sample per spell think. An error ends the watch, so his handle gets its own order functions back, and is
-- printed once.
function X.BlastWatchThink()
	local ok, err = pcall(X.WatchBlastOrder)
	if not ok then
		pcall(X.EndBlastWatch)
	end
	X.ReportLogError("blast-watch", ok, err)
end
-- One line per lost cast (BlastRules.NotCastLogSlot: at most 3 in 5 s, more= counts the ones left out).
-- why= (BlastRules.NotCastWhy). lua= / luaN= / luaLate= (BlastRules.ReplacedBy): the first order one of our scripts
-- gave while the Blast Off order was still his, as <order>@<folder>/<file>:<line>, and how many such; none when there
-- was none (the order that replaced it was not ours); the count of our orders given after it was already gone.
-- kind= the blast line's why=. age= seconds since the order; held= how long the order was seen (age less held is the
-- gap between the two thinks in which it went). phase= / phaseFor= the cast point was seen, and for how long at the
-- last think that saw the order. dist0= / dist= / range= he to the landing at the order and now, against the real cast
-- range (farther: a walk-in first). act= / queue= his action type and queue now, actLast= / queueLast= at the last
-- think that saw the order (act=11 is the Delay queued behind Blast Off). mode= / desire= / modeLast= / mode0= his
-- active mode now, at the last think that saw the order, and at the order. last= the last cast order through our
-- wrappers and its age. stun= / hex= / silence= / root= on this think or the one before. orders= Blast Off orders in
-- a row (BlastRules.REORDER_WINDOW).
function X.LogBlastNotCast(w, why, now, sample, queued, act)
	bot._blastNotCastLog = bot._blastNotCastLog or {}
	if not BlastRules.NotCastLogSlot(bot._blastNotCastLog, now) then
		bot._blastNotCastMore = (bot._blastNotCastMore or 0) + 1
		return
	end
	local more = bot._blastNotCastMore or 0
	bot._blastNotCastMore = 0
	local lua, luaN, luaLate = BlastRules.ReplacedBy(w.watched == true, BlastRules.OrdersSince(w.lua, w.lastAt))
	local before = w.sample or {}
	local activeName = "-"
	local active = bot:GetCurrentActiveAbility()
	if active ~= nil and not active:IsNull() then
		activeName = active:GetName()
	end
	local lastCast = "-"
	local lastAbility = bot._lastCastAbility
	if lastAbility ~= nil and bot._lastCastAt ~= nil then
		local okName, lastName = pcall(function()
			return lastAbility:GetName()
		end)
		lastCast = string.format("%s@%.1f", okName and tostring(lastName) or "?", now - bot._lastCastAt)
	end
	print(
		string.format(
			"[SHy-TECHIES] t=%.0f techies blast-not-cast why=%s lua=%s luaN=%d luaLate=%d kind=%s age=%.2f held=%.2f"
				.. " phase=%s phaseFor=%.2f dist0=%d dist=%d range=%d act=%d actLast=%d queue=%d queueLast=%d mode=%d"
				.. " desire=%.2f modeLast=%d mode0=%d using=%s casting=%s active=%s last=%s stun=%s hex=%s silence=%s"
				.. " root=%s mp=%d cost=%d hp=%.2f orders=%d more=%d",
			now,
			why,
			lua,
			luaN,
			luaLate,
			w.kind,
			now - w.at,
			w.lastAt - w.at,
			w.phaseAt ~= nil and "yes" or "no",
			w.phaseAt ~= nil and (w.lastAt - w.phaseAt) or 0,
			math.floor(w.dist0 or 0),
			w.loc ~= nil and math.floor(GetUnitToLocationDistance(bot, w.loc)) or 0,
			w.range,
			act or -1,
			w.actLast or -1,
			queued,
			w.queueLast or -1,
			bot:GetActiveMode() or -1,
			bot:GetActiveModeDesire() or 0,
			w.modeLast or -1,
			w.mode0 or -1,
			tostring(bot:IsUsingAbility()),
			tostring(bot:IsCastingAbility()),
			activeName,
			lastCast,
			(sample.stun or before.stun) and "yes" or "no",
			(sample.hex or before.hex) and "yes" or "no",
			(sample.silence or before.silence) and "yes" or "no",
			(sample.root or before.root) and "yes" or "no",
			math.floor(bot:GetMana()),
			blastOffAbility:GetManaCost(),
			Fu.GetHP(bot),
			w.orders,
			more
		)
	)
end
-- Log only (game 138 fix, MineRules.OrderPlanted): marks the mine order out as planted on the think its charge is
-- spent or the 0.25 s cooldown runs, so a charge that comes back before the next order no longer reads as no plant.
-- The charge count already takes the mana drop into account: ChargeTracker spends a charge on the cast phase or on a
-- mana drop of the mine's cost while an order is pending.
function X.WatchMineOrder()
	local order = bot._mineOrder
	if order == nil or order.planted then
		return
	end
	if
		MineRules.OrderPlanted({
			chargesThen = order.charges,
			charges = X.MineCharges(),
			cdLeft = proximityMinesAbility:GetCooldownTimeRemaining(),
		})
	then
		order.planted = true
	end
end
function X.SkillsComplement()
	-- Detonate M.A.D. still works while Techies is dead or already acting.
	if X.ConsiderDetonateMad() > 0 then
		local detonateAbility = X.MadDetonate()
		if detonateAbility ~= nil then
			X.LogTechies("mad-detonate why=" .. tostring(bot._madDetonateWhy), 0, bot._madLoc or bot:GetLocation())
			bot:Action_UseAbility(detonateAbility)
		end
		bot._madLoc = nil
		bot._madDetonateAt = nil
		bot._madBarrelAt = nil
		return
	end
	-- An escape Blast Off that never went on cooldown (game 031, 6:56: ordered, then not cast;
	-- 1s cast point while being hit): log what stopped it.
	if bot._escapeBlastAt ~= nil and DotaTime() - bot._escapeBlastAt >= 1.6 then
		if blastOffAbility:IsTrained() and blastOffAbility:GetCooldownTimeRemaining() <= 0 then
			X.ReportLogError("escape-not-cast", pcall(X.LogEscapeNotCast))
		end
		bot._escapeBlastAt = nil
		bot._escapeBlastLoc = nil
	end
	-- When the flight of the last Blast Off began, for the post-blast steps (X.BlastLandedAt).
	X.TrackBlastFlight()
	-- Log only (game 246): what became of the last Blast Off order; blast-not-cast when it was never cast.
	X.BlastWatchThink()
	-- Log only (game 138 fix): note a mine order's plant on the think it happens.
	X.ReportLogError("mine-watch", pcall(X.WatchMineOrder))
	-- The first mine of the post-blast triangle in the air. Before the gate below: the Delay queued behind Blast Off
	-- holds every other spell until he lands. In a pcall: it runs on every think in front of all his spells, and a new
	-- rule's error must not take them all down (logged once).
	local okAir, airOrdered = pcall(X.ConsiderAirMine)
	if not okAir and not bot._airErrLogged then
		bot._airErrLogged = true
		pcall(print, string.format("[SHy-ERROR] t=%.0f techies air-mine: %s", DotaTime(), tostring(airOrdered)))
	elseif okAir and airOrdered then
		return
	end
	if Fu.CanNotUseAbility(bot) then
		return
	end
	if X.MadHoldActive() then
		return
	end
	local context = AbilityContext.Build(bot)
	isEngaging = context.isEngaging
	isRetreating = context.isRetreating
	isAttacking = Fu.IsAttacking(bot)
	hpRatio = context.hp
	botTarget = context.target
	mineDamage = proximityMinesAbility:GetSpecialValueInt("damage")
	twoMinesDamage = mineDamage * 2
	-- Blast Off first, never waiting on the Tazer. The Tazer and the mines are extras queued
	-- behind it when they are up: the Tazer on Techies after he lands (speed, and a disarm on
	-- whoever hits him in the middle of the fight), then mines around the stunned target.
	-- The old order put the Tazer first (0.1s cast and a 0.6s wait), which delayed the stun,
	-- and Blast Off was held back whenever the Tazer was not ready to go with it.
	-- Just landed from Blast Off: plant the mine triangle first, one mine per think. The mines
	-- queued behind Blast Off are wiped by any other order before he lands (17:30: blast, no
	-- mines), and the stunned-target rule below runs too late, after Tazer and Sticky Bomb.
	-- Landed: Veil of Discord first (enemies take more spell damage), then the mine triangle,
	-- then Sticky Bomb on the nearest enemy hero.
	local veil = X.ConsiderPostBlastVeil()
	if veil ~= nil then
		bot._veilBlastAt = bot._blastAt
		X.LogTechies("post-blast-veil", 0, bot:GetLocation())
		bot:Action_UseAbility(veil)
		return
	end
	-- Scepter: Minefield Sign first (one per Blast Off), on himself (10 range): the triangle goes
	-- around him, inside its radius, invulnerable and with +15% damage (Valve data).
	local postBlastSign, postBlastEnemies = X.ConsiderPostBlastSign()
	if postBlastSign then
		bot._signBlastAt = bot._blastAt
		X.LogTechies(string.format("post-blast-sign enemies=%d", postBlastEnemies), 0, bot:GetLocation())
		-- Only one sign at a time (datafeed hero_id=105): this one replaces any other and takes the 60s cooldown, so a
		-- spot the standing-sign rule holds is dropped (it must not log minefield-sign-placed for this cast).
		bot._signSpot = nil
		bot._lastSign = { location = bot:GetLocation(), untilTime = DotaTime() + 240 }
		bot:Action_UseAbilityOnLocation(minefieldSignAbility, bot:GetLocation())
		return
	end
	-- Once per Blast Off, after landing: a mine plan around him (a stunned enemy hero near) or the back-off, never
	-- both (game 131 t=1137, 1270, 1413: it planted after deciding to back off). Then one plan step per think.
	X.ConsiderPostBlastMines()
	if X.StepMinePlan() then
		return
	elseif X.RunPostBlastBackoff() then
		return
	end
	-- A finished 3-mine stack with 2+ enemy heroes around it: the Minefield Sign on it (Scepter).
	local stackSign = X.ConsiderStackSign()
	if stackSign ~= nil then
		bot:Action_UseAbilityOnLocation(minefieldSignAbility, stackSign)
		return
	end
	local madPlant, madLoc = X.ConsiderPostBlastMad()
	if madPlant ~= nil then
		bot._madBlastAt = bot._blastAt
		X.PlantMad(madPlant, madLoc, "post-blast")
		return
	end
	local stickyLoc = X.ConsiderPostBlastSticky()
	if stickyLoc ~= nil then
		bot._stickyBlastAt = bot._blastAt
		X.LogTechies("post-blast-sticky", 0, stickyLoc)
		bot:Action_UseAbilityOnLocation(stickyBombAbility, stickyLoc)
		return
	end
	-- Then out with Force Staff: turn toward home first (it pushes the way he faces).
	if X.ConsiderPostBlastEscape() then
		return
	end
	-- Short on mana for a Blast Off and its follow-up (Tazer, one mine): Soul Ring now, Blast Off next think.
	if X.ConsiderSoulRingForBlast() then
		return
	end
	blastOffDesire, blastOffLocation, blastOffWhy = X.ConsiderBlastOff()
	if blastOffDesire > 0 then
		bot:Action_ClearActions(false)
		-- Sticky Bomb first (user call), then Blast Off: only when it is ready, an enemy hero is
		-- in its cast range and near the landing spot, and there is mana for both. Otherwise
		-- Blast Off goes alone, as before; Sticky never holds it back.
		local stickyFirst = false
		local manaLeft = bot:GetMana() - blastOffAbility:GetManaCost()
		if
			blastOffWhy ~= "escape"
			and stickyBombAbility:IsTrained()
			and stickyBombAbility:IsFullyCastable()
			and manaLeft >= stickyBombAbility:GetManaCost()
		then
			local range = stickyBombAbility:GetCastRange() + 100
			local best, bestDist = nil, math.huge
			for _, enemy in pairs(Fu.GetNearbyHeroes(bot, range, true, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(enemy)
					and Fu.CanCastOnNonMagicImmune(enemy)
					and not Fu.IsSuspiciousIllusion(enemy)
					and GetUnitToLocationDistance(enemy, blastOffLocation) <= 450
				then
					local dist = GetUnitToLocationDistance(enemy, blastOffLocation)
					if dist < bestDist then
						best, bestDist = enemy, dist
					end
				end
			end
			if best ~= nil then
				local stickyLoc = Fu.IsDisabled(best) and best:GetLocation() or best:GetExtrapolatedLocation(0.5)
				bot:ActionQueue_UseAbilityOnLocation(stickyBombAbility, stickyLoc)
				manaLeft = manaLeft - stickyBombAbility:GetManaCost()
				stickyFirst = true
				X.LogTechies("pre-blast-sticky", 0, stickyLoc)
			end
		end
		bot:ActionQueue_UseAbilityOnLocation(blastOffAbility, blastOffLocation)
		-- The cast point is spent before the next queued order; the 0.75s flight is not.
		bot:ActionQueue_Delay(math.max(0.3, blastOffAbility:GetSpecialValueFloat("duration")) + 0.1)
		local tazer = false
		if X.TazerUsable() and manaLeft >= reactiveTazerAbility:GetManaCost() then
			if X.TazerIsUnitTarget() then
				bot:ActionQueue_UseAbilityOnEntity(reactiveTazerAbility, bot)
			else
				bot:ActionQueue_UseAbility(reactiveTazerAbility)
			end
			bot._tazerCastAt = DotaTime()
			manaLeft = manaLeft - reactiveTazerAbility:GetManaCost()
			tazer = true
		end
		-- No mines queued behind Blast Off: the mines have a 0.25 s cooldown between casts (game files, see
		-- X.MineCharges), so three queued back to back did not all go out, and the charge tracker counted three
		-- anyway. After landing, X.ConsiderPostBlastMines decides once: a mine plan (one mine per think,
		-- X.StepMinePlan) or the back-off.
		-- A team-fight blast also prints the kill estimate (2026-12-25 decision): killEst= estCombo= estDmg= estHp=,
		-- `-` when the "kills alone" exception was not what let it through. The 5 s mute reads the line without it,
		-- so a re-ordered blast is not printed again just because the target's HP moved.
		-- landDist= is Techies to the ordered spot, kept out of the mute for the same reason. mode= is his active mode
		-- at the order (games 276-305 fix, log only): the lost orders' blast-not-cast lines carry mode0=, and this line
		-- gives the share of all orders per mode to read them against (2 attack, 4 retreat and 19 evasive maneuvers are
		-- Valve's Thinks for him).
		local blastLine =
			string.format("blast why=%s tazer=%s%s", blastOffWhy or "?", tostring(tazer), bot._blastNote or "")
		local landDist = string.format(
			" landDist=%.0f mode=%d",
			GetUnitToLocationDistance(bot, blastOffLocation),
			bot:GetActiveMode()
		)
		X.LogTechies(
			blastLine .. landDist .. (blastOffWhy == "fight" and bot._blastEst or ""),
			0,
			blastOffLocation,
			blastLine
		)
		-- Log only (game 246): follow this order until it is cast or gone (X.WatchBlastOrder).
		X.ReportLogError("blast-watch-start", pcall(X.StartBlastWatch, blastOffWhy, blastOffLocation))
		-- The escape check (X.LogEscapeNotCast) follows the newest Blast Off order only: a later order of another kind
		-- ends it (game 287 t=2679: `escape-not-cast why=unknown queue=2 act=6` with a save order pending), and that
		-- order has its own watch (blast-not-cast).
		bot._escapeBlastAt = nil
		bot._escapeBlastLoc = nil
		if blastOffWhy == "escape" then
			bot._escapeBlastAt = DotaTime()
			bot._escapeBlastLoc = blastOffLocation
			-- A death since the order makes the check stale (game 276 t=3078: a buyback 2.4 s after it).
			bot._escapeBlastDeaths = X.DeathCount()
			-- No mid-air mine on an escape: an earlier Blast Off cut in its cast point leaves _blastAt set, and its
			-- air step would read this flight as its own.
			if bot._blastAt ~= nil then
				bot._air = { blastAt = bot._blastAt, ended = true }
			end
		end
		if blastOffWhy ~= "escape" then
			-- With Sticky in front, Blast Off starts one Sticky cast later; the landing steps
			-- (mines, M.A.D., ...) are timed from here.
			bot._blastAt = DotaTime() + (stickyFirst and math.max(0, stickyBombAbility:GetCastPoint()) or 0)
			bot._blastLoc = blastOffLocation
			-- The mid-air mine (X.ConsiderAirMine) replaces this queue and sends the Tazer again when it was in it.
			bot._blastTazerQueued = tazer
			if stickyFirst then
				-- Sticky already thrown: no second one after landing.
				bot._stickyBlastAt = bot._blastAt
			end
		end
		return
	end
	local tazerWhy
	tazerDesire, tazerTarget, tazerWhy = X.ConsiderReactiveTazer()
	if tazerDesire > 0 then
		X.NoteTazerOrder(tazerTarget or bot, tazerWhy)
		-- Unit-target only in a version where it can go on an ally. Otherwise it is a self cast.
		if X.TazerIsUnitTarget() then
			bot:Action_UseAbilityOnEntity(reactiveTazerAbility, tazerTarget or bot)
		else
			bot:Action_UseAbility(reactiveTazerAbility)
		end
		bot._tazerCastAt = DotaTime()
		return
	end
	-- No manual Tazer detonation. Popping it early throws away the speed and the disarm on
	-- attackers, and the blast goes off by itself when the buff ends.
	stickyBombDesire, stickyBombLocation = X.ConsiderStickyBomb()
	if stickyBombDesire > 0 then
		bot:Action_UseAbilityOnLocation(stickyBombAbility, stickyBombLocation)
		return
	end
	plantDesire, plantLocation = X.ConsiderPlantMad()
	if plantDesire > 0 then
		X.PlantMad(X.MadPlant(), plantLocation)
		return
	end
	bot._mineStackCenter = nil
	plantDesire, plantLocation = X.ConsiderProximityMines()
	if plantDesire > 0 then
		if bot._mineStackCenter ~= nil then
			X.NoteMineStack(bot._mineStackCenter, "triangle")
		end
		X.OrderMine(plantLocation, X._mineKind or "mine")
		return
	end
	minefieldSignDesire, minefieldSignLocation = X.ConsiderMineFieldSign()
	if minefieldSignDesire > 0 then
		bot:Action_UseAbilityOnLocation(minefieldSignAbility, minefieldSignLocation)
		return
	end
end
-- Sticky Bomb (datafeed): 0.1s cast point, flies at 500 with 2000 acceleration, sticks to an enemy
-- hero within 300 of the landing, explodes 2s later in a 350 radius.
-- A hero: aimed where he will be when the bomb lands (cast point + flight), kept in cast range.
local function StickyHeroSpot(hero, range, speed, accel)
	local loc = hero:GetLocation()
	if not Fu.IsDisabled(hero) then
		local eta = stickyBombAbility:GetCastPoint()
			+ Fu.GetETAWithAcceleration(GetUnitToUnitDistance(bot, hero), speed, accel)
		loc = hero:GetExtrapolatedLocation(eta)
	end
	if GetUnitToLocationDistance(bot, loc) > range then
		loc = Fu.Site.GetXUnitsTowardsLocation(bot, loc, range)
	end
	return loc
end
-- Creeps: the spot in cast range that has the most of them within 300 (the 350 blast, less the
-- creeps' drift over the fuse). Candidates: each creep, each pair's midpoint and the center.
local STICKY_AOE = 300
local function StickyCreepSpot(units, range)
	local list = {}
	for _, unit in pairs(units or {}) do
		if Fu.IsValid(unit) then
			table.insert(list, unit)
		end
	end
	if #list == 0 then
		return nil, 0
	end
	local candidates = { Fu.GetCenterOfUnits(list) }
	for i = 1, #list do
		local firstLocation = list[i]:GetLocation()
		table.insert(candidates, firstLocation)
		for j = i + 1, #list do
			table.insert(candidates, (firstLocation + list[j]:GetLocation()) / 2)
		end
	end
	local best, bestCount, bestSum = nil, 0, math.huge
	for _, loc in ipairs(candidates) do
		if GetUnitToLocationDistance(bot, loc) <= range then
			local count, sum = 0, 0
			for _, unit in ipairs(list) do
				local dist = GetUnitToLocationDistance(unit, loc)
				if dist <= STICKY_AOE then
					count = count + 1
					sum = sum + dist
				end
			end
			if count > bestCount or count == bestCount and sum < bestSum then
				best, bestCount, bestSum = loc, count, sum
			end
		end
	end
	return best, bestCount
end
function X.ConsiderStickyBomb()
	if not stickyBombAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = Fu.GetProperCastRange(false, bot, stickyBombAbility:GetCastRange())
	local damage = stickyBombAbility:GetSpecialValueInt("damage")
	local speed = stickyBombAbility:GetSpecialValueInt("speed")
	local acceleration = stickyBombAbility:GetSpecialValueInt("acceleration")
	local abilityLevel = stickyBombAbility:GetLevel()
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(enemiesInRange) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not X.IsCursedByWyvern(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			return BOT_ACTION_DESIRE_HIGH, StickyHeroSpot(enemyHero, castRange, speed, acceleration)
		end
	end
	local alliesInRange = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	for _, allyHero in pairs(alliesInRange) do
		local allyNearbyEnemies = Fu.GetNearbyHeroes(allyHero, 1200, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(allyNearbyEnemies) do
			if
				Fu.IsValidHero(allyHero)
				and Fu.IsRetreating(allyHero)
				and allyHero:WasRecentlyDamagedByAnyHero(1.5)
				and not allyHero:IsIllusion()
			then
				if
					Fu.IsValidHero(enemyHero)
					and Fu.CanCastOnNonMagicImmune(enemyHero)
					and Fu.IsInRange(bot, enemyHero, castRange)
					and Fu.IsChasingTarget(enemyHero, allyHero)
					and not Fu.IsDisabled(enemyHero)
					and not Fu.IsTaunted(enemyHero)
					and not Fu.IsSuspiciousIllusion(enemyHero)
					and not X.IsCursedByWyvern(enemyHero)
					and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				then
					return BOT_ACTION_DESIRE_HIGH, StickyHeroSpot(enemyHero, castRange, speed, acceleration)
				end
			end
		end
	end
	if isEngaging then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not X.IsCursedByWyvern(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			local enemiesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget then
				return BOT_ACTION_DESIRE_HIGH, StickyHeroSpot(botTarget, castRange, speed, acceleration)
			end
		end
	end
	if isRetreating then
		local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and not X.IsCursedByWyvern(enemyHero)
			then
				local alliesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				if
					alliesNearEnemy ~= nil
					and enemiesNearEnemy ~= nil
					and (#enemiesNearEnemy > #alliesNearEnemy or bot:WasRecentlyDamagedByAnyHero(2))
				then
					return BOT_ACTION_DESIRE_HIGH, StickyHeroSpot(enemyHero, castRange, speed, acceleration)
				end
			end
		end
	end
	-- Any other time, in any mode, outnumbered or not: a chip on an enemy hero in range while the mana left still pays
	-- for the combo (2026-12-24 decision). Before the creep rules, so a wave or a camp never takes the bomb from a hero.
	local chipSpot = X.ConsiderStickyChip(speed, acceleration)
	if chipSpot ~= nil then
		return BOT_ACTION_DESIRE_HIGH, chipSpot
	end
	if (Fu.IsPushing(bot) or Fu.IsDefending(bot)) and abilityLevel >= 3 and not Fu.IsThereNonSelfCoreNearby(1000) then
		local spot, count = StickyCreepSpot(bot:GetNearbyLaneCreeps(castRange + STICKY_AOE, true), castRange)
		if spot ~= nil and count >= 4 and Fu.GetMP(bot) > 0.5 then
			return BOT_ACTION_DESIRE_HIGH, spot
		end
	end
	if Fu.IsFarming(bot) and Fu.GetManaAfter(stickyBombAbility:GetManaCost()) > 0.3 then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(castRange + STICKY_AOE)
		local spot, count = StickyCreepSpot(neutralCreeps, castRange)
		if
			spot ~= nil
			and (count >= 2 or count >= 1 and Fu.IsValid(neutralCreeps[1]) and neutralCreeps[1]:IsAncientCreep())
		then
			return BOT_ACTION_DESIRE_HIGH, spot
		end
		spot, count = StickyCreepSpot(bot:GetNearbyLaneCreeps(castRange + STICKY_AOE, true), castRange)
		if spot ~= nil and count >= 3 then
			return BOT_ACTION_DESIRE_HIGH, spot
		end
	end
	if Fu.IsLaning(bot) then
		local killableCreeps = {}
		local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not X.IsCursedByWyvern(enemyHero)
			then
				local enemyTowers = enemyHero:GetNearbyTowers(600, true)
				if
					enemyTowers ~= nil
					and #enemyTowers >= 1
					and Fu.IsValidBuilding(enemyTowers[1])
					and enemyTowers[1]:GetAttackTarget() == enemyHero
				then
					return BOT_ACTION_DESIRE_HIGH, StickyHeroSpot(enemyHero, castRange, speed, acceleration)
				end
			end
		end
		-- The bomb latches the nearest enemy hero at the landing spot. A lane poke is worth the mana.
		if Fu.GetManaAfter(stickyBombAbility:GetManaCost()) > 0.4 then
			for _, enemyHero in pairs(enemiesInRange) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.CanCastOnNonMagicImmune(enemyHero)
					and Fu.IsInRange(bot, enemyHero, castRange)
					and not Fu.IsSuspiciousIllusion(enemyHero)
					and not X.IsCursedByWyvern(enemyHero)
					and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
					and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
					and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
				then
					return BOT_ACTION_DESIRE_HIGH, StickyHeroSpot(enemyHero, castRange, speed, acceleration)
				end
			end
		end
		for _, creep in pairs(bot:GetNearbyLaneCreeps(castRange + STICKY_AOE, true) or {}) do
			if Fu.IsValid(creep) and creep:GetHealth() <= damage then
				table.insert(killableCreeps, creep)
			end
		end
		local spot, count = StickyCreepSpot(killableCreeps, castRange)
		if
			spot ~= nil
			and count >= 2
			and Fu.GetMP(bot) > 0.35
			and Fu.CanBeAttacked(killableCreeps[1])
			and not Fu.IsThereNonSelfCoreNearby(1200)
		then
			return BOT_ACTION_DESIRE_HIGH, spot
		end
	end
	if Fu.IsDoingRoshan(bot) then
		-- Also while he stands out of Roshan's reach (a step-out or a rotate of mode_roshan_generic.lua): Sticky Bomb
		-- reaches 1000 (npc_dota_hero_techies.txt, techies_sticky_bomb AbilityCastRange), farther than the step-out
		-- spot. Live game on bebd18b, 37:37 (maintainer: "techies just standing outside roshan ... he can cast sticky
		-- bomb from outside pit"): `step-out-hold hp=794 need=945` for 7 s, about 950 from Roshan, with no cast,
		-- because the cast needed him to be attacking.
		local now = DotaTime()
		-- A #518 hold-back at the pit (`_roshHoldbackUntil`) counts too (maintainer, 2026-12-27; game 257 t=2248-2275:
		-- held ~950 from Roshan for 27 s against an unseen Echo Slam, no cast).
		local steppedOut = now < (bot._roshStepOutUntil or -999)
			or now < (bot._roshRotateUntil or -999)
			or now < (bot._roshHoldbackUntil or -999)
		local roshan = Fu.IsRoshan(botTarget) and botTarget or nil
		if roshan == nil and steppedOut then
			for _, creep in pairs(bot:GetNearbyNeutralCreeps(castRange) or {}) do
				if Fu.IsRoshan(creep) then
					roshan = creep
					break
				end
			end
		end
		-- Stepped out: only inside the real cast range (game 287 fix). castRange carries the usual +200 walk-in margin
		-- (Fu.GetProperCastRange), so at t=2094 he was sent in from 1017 (`sticky-rosh why=stepped-out dist=1017`),
		-- a walk back toward Roshan in the middle of a step-out.
		local roshRange = castRange
		local exactRange = stickyBombAbility:GetCastRange()
		if steppedOut and exactRange ~= nil and exactRange >= 100 then
			roshRange = math.min(castRange, exactRange)
		end
		if
			roshan ~= nil
			and Fu.CanCastOnNonMagicImmune(roshan)
			and Fu.IsInRange(bot, roshan, roshRange)
			and (isAttacking or steppedOut)
		then
			if steppedOut and now >= (bot._stickyRoshLogAt or -999) then
				bot._stickyRoshLogAt = now + 5
				print(
					string.format(
						"[SHy-TECHIES] t=%.0f techies sticky-rosh why=stepped-out dist=%.0f roshHp=%.2f hp=%.2f mp=%.2f",
						now,
						GetUnitToUnitDistance(bot, roshan),
						Fu.GetHP(roshan),
						Fu.GetHP(bot),
						Fu.GetMP(bot)
					)
				)
			end
			if steppedOut then
				-- The step-out's walk is a mode Think order and would replace the cast: a short cast hold
				-- (OhaCastGuard) keeps the mode Thinks off until the bomb is out.
				bot._castHoldUntil = math.max(bot._castHoldUntil or -999, now + stickyBombAbility:GetCastPoint() + 0.3)
			end
			return BOT_ACTION_DESIRE_HIGH, roshan:GetLocation()
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, castRange) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	local killableCreeps = {}
	local laneCreeps = bot:GetNearbyLaneCreeps(castRange + STICKY_AOE, true)
	for _, creep in pairs(laneCreeps or {}) do
		if Fu.IsValid(creep) and creep:GetHealth() <= damage then
			table.insert(killableCreeps, creep)
		end
	end
	local spot, count = StickyCreepSpot(killableCreeps, castRange)
	if spot ~= nil and count >= 3 and Fu.CanBeAttacked(killableCreeps[1]) and not Fu.IsThereNonSelfCoreNearby(1200) then
		return BOT_ACTION_DESIRE_HIGH, spot
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Sticky Bomb at an enemy hero in range at any time (maintainer, 2026-12-24 live: "sticky bomb at enemies in range
-- anytime when remaining mana is enough for combo"). Live game t=3884-3892 (64:44-64:52): Primal Beast fought four Dire
-- heroes at our Ancient and Techies, at 2265 mana, threw no Sticky (maintainer, live): no kill, no ally retreating yet,
-- and the engage rule needs our heroes near the target to match theirs (2 v 4). Now: any mode, outnumbered or not,
-- while the mana left after the bomb still pays for one Blast Off, one Reactive Tazer and one Proximity Mine when a
-- charge is up (BlastRules.ChipManaOk; the mine: maintainer 2026-12-24, as the Soul Ring reserve counts it). Not in laning mode: the lane poke keeps its 40% floor there,
-- since his lane mana sat at 134-226 against that 160 reserve (live game t=187-455). The real cast range (game files:
-- 1000), not the padded 1200, so the order never walks him toward them first; the lowest-HP hero first. Channelling and
-- the M.A.D. hold are stopped before this in SkillsComplement. Returns the spot or nil; logs [SHy-TECHIES] techies
-- sticky-chip (every 2 s at most; the bomb's cooldown is 7-16 s).
function X.ConsiderStickyChip(speed, acceleration)
	if Fu.IsLaning(bot) then
		return nil
	end
	local cost = stickyBombAbility:GetManaCost()
	local ok, spare, reserve = BlastRules.ChipManaOk({
		mana = bot:GetMana(),
		cost = cost,
		blast = blastOffAbility:IsTrained() and blastOffAbility:GetManaCost() or 0,
		tazer = reactiveTazerAbility:IsTrained() and reactiveTazerAbility:GetManaCost() or 0,
		mine = (proximityMinesAbility:IsTrained() and not proximityMinesAbility:IsHidden() and X.MineCharges() >= 1)
				and proximityMinesAbility:GetManaCost()
			or 0,
	})
	if not ok then
		return nil
	end
	local range = stickyBombAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 1000
	end
	local best, bestHp, count = nil, math.huge, 0
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, range, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, range)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not X.IsCursedByWyvern(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			count = count + 1
			if enemyHero:GetHealth() < bestHp then
				best, bestHp = enemyHero, enemyHero:GetHealth()
			end
		end
	end
	if best == nil then
		return nil
	end
	if DotaTime() >= (bot._stickyChipLogAt or -99) + 2 then
		bot._stickyChipLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies sticky-chip target=%s targetHp=%.2f mp=%d cost=%d reserve=%d spare=%d mode=%d enemies=%d",
				DotaTime(),
				(string.gsub(best:GetUnitName(), "npc_dota_hero_", "")),
				Fu.GetHP(best),
				math.floor(bot:GetMana()),
				cost,
				reserve,
				math.floor(spare),
				bot:GetActiveMode(),
				count
			)
		)
	end
	return StickyHeroSpot(best, range, speed, acceleration)
end
local function HeroIsBeingHit(hero)
	if hero == nil or not hero:IsAlive() then
		return false
	end
	if hero:WasRecentlyDamagedByAnyHero(2.0) then
		return true
	end
	local foes = Fu.GetNearbyHeroes(hero, 800, true, BOT_MODE_NONE)
	for _, foe in pairs(foes or {}) do
		if Fu.IsValidHero(foe) and not foe:IsIllusion() and foe:GetAttackTarget() == hero then
			return true
		end
	end
	return false
end
-- The real cast range (datafeed hero_id=105: 600), not the padded one. Techies' attack range is also 600, so the
-- padded range read 800: an ally 600-800 away made the order a walk first, and while he was rooted it was re-sent
-- every think (game 122 t=1294-1295, three tazer lines on Sniper, `retreat-hold-skip why=rooted`).
local function TazerCastRange()
	local range = reactiveTazerAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 600
	end
	return range
end
local function AllyCanTakeTazer(ally, range)
	return ally ~= nil
		and ally ~= bot
		and Fu.IsValidHero(ally)
		and not ally:IsIllusion()
		and Fu.IsInRange(bot, ally, range)
		and not ally:HasModifier("modifier_techies_reactive_tazer")
		and Fu.CanCastOnNonMagicImmune(ally)
end
-- Enemy heroes chasing or attacking the ally (each counted once).
local function AllyThreats(ally)
	local threats = 0
	for _, foe in pairs(Fu.GetNearbyHeroes(ally, 1000, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(foe)
			and not Fu.IsSuspiciousIllusion(foe)
			and (foe:GetAttackTarget() == ally or Fu.IsChasingTarget(foe, ally))
		then
			threats = threats + 1
		end
	end
	return threats
end
-- Why an ally needs the Tazer to get away, or nil (TazerRules.AllyFleeWhy): HP < 0.5, or HP < 0.7
-- with two enemy heroes chasing or hitting her. Game 122: 13 ally casts, some at 0.78-1.00 HP
-- (evasive maneuvers counted as retreating; two enemies merely near counted as hitting).
local function AllyIsFleeing(ally)
	local hp = Fu.GetHP(ally)
	if hp >= TazerRules.PRESSED_HP then
		return nil
	end
	return TazerRules.AllyFleeWhy({
		hp = hp,
		retreating = Fu.IsRetreating(ally) and ally:WasRecentlyDamagedByAnyHero(3.0),
		beingHit = HeroIsBeingHit(ally),
		threats = AllyThreats(ally),
	})
end
-- Mana check for an ally cast (TazerRules.AllyCastGate): keep Blast Off + his own Tazer, and none
-- while an enemy hero is within 900 of Techies. Returns ok, why, spare, reserve.
function X.TazerAllyGate()
	local enemiesNear = 0
	for _, foe in pairs(Fu.GetNearbyHeroes(bot, TazerRules.SELF_THREAT_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(foe) and not Fu.IsSuspiciousIllusion(foe) then
			enemiesNear = enemiesNear + 1
		end
	end
	return TazerRules.AllyCastGate({
		mana = bot:GetMana(),
		tazerCost = reactiveTazerAbility:GetManaCost(),
		blastCost = blastOffAbility:IsTrained() and blastOffAbility:GetManaCost() or 0,
		enemiesNearSelf = enemiesNear,
	})
end
-- [SHy-TECHIES] tazer-skip: an ally needed the Tazer but the gate kept it (every 8s at most).
function X.LogTazerSkip(ally, why, gateWhy, spare, reserve)
	if DotaTime() < (bot._tazerSkipLogAt or -999) then
		return
	end
	bot._tazerSkipLogAt = DotaTime() + 8
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies tazer-skip target=%s why=%s gate=%s targetHp=%.2f mp=%d reserve=%d spare=%d",
			DotaTime(),
			(string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
			why,
			gateWhy,
			Fu.GetHP(ally),
			math.floor(bot:GetMana()),
			reserve,
			math.floor(spare)
		)
	)
end
-- Why an ally is going in (worth the Tazer), or nil. Attack mode alone is not enough: an
-- enemy hero has to be close to her.
local function AllyIsInitiating(ally)
	-- A real kill try (enemy below 50% HP) or a team fight. A lane trade on a healthy enemy
	-- counted (game 014: 5 of 13 casts on Lich at 89-100% HP, enemy healthy).
	local teamFight = Fu.IsInTeamFight(ally, 1200)
	local foes = Fu.GetNearbyHeroes(ally, 1000, true, BOT_MODE_NONE)
	for _, foe in pairs(foes or {}) do
		if Fu.IsValidHero(foe) and not Fu.IsSuspiciousIllusion(foe) and (teamFight or Fu.GetHP(foe) < 0.5) then
			if Fu.IsChasingTarget(ally, foe) then
				return "initiate-chase"
			end
			if Fu.IsGoingOnSomeone(ally) and GetUnitToUnitDistance(ally, foe) <= 700 then
				return "initiate"
			end
		end
	end
	return nil
end
-- [SHy-TECHIES] tazer target=... why=..., once per cast decision (X.NoteTazerOrder). ally=yes|no and
-- cast=flee|initiate|self let a check pick the ally lines; mp is his mana before the cast, spare the mana
-- left after it beyond the reserve (Blast Off + his own Tazer).
function X.LogTazer(target, why)
	local reserve = TazerRules.Reserve(
		reactiveTazerAbility:GetManaCost(),
		blastOffAbility:IsTrained() and blastOffAbility:GetManaCost() or 0
	)
	local mana = bot:GetMana()
	local cast = "self"
	if target ~= bot then
		cast = string.find(why or "", "^flee") and "flee" or "initiate"
	end
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies tazer target=%s why=%s ally=%s cast=%s targetHp=%.2f mode=%d mp=%d reserve=%d spare=%d",
			DotaTime(),
			target == bot and "self" or (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			why or "?",
			target == bot and "no" or "yes",
			cast,
			Fu.GetHP(target),
			target:GetActiveMode(),
			math.floor(mana),
			reserve,
			math.floor(mana - reactiveTazerAbility:GetManaCost() - reserve)
		)
	)
end
-- One log line per cast decision. The same target ordered again within 2s is a re-send of that
-- decision (the order was replaced by another step, or he could not reach the target): no new line,
-- and one tazer-not-cast line after 5 re-sends (game 122 t=1294-1295: three tazer lines on Sniper).
function X.NoteTazerOrder(target, why)
	local order = bot._tazerOrder
	local now = DotaTime()
	local step = TazerRules.OrderStep({
		sameTarget = order ~= nil and order.target == target,
		age = order ~= nil and now - order.at or nil,
		resends = order ~= nil and order.resends or 0,
	})
	if step == "new" then
		bot._tazerOrder = { target = target, at = now, resends = 0 }
		X.LogTazer(target, why)
		return
	end
	order.resends = order.resends + 1
	if step == "report" then
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies tazer-not-cast target=%s why=%s resends=%d age=%.1f dist=%d rooted=%s act=%d",
				now,
				target == bot and "self" or (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				why or "?",
				order.resends,
				now - order.at,
				math.floor(GetUnitToUnitDistance(bot, target)),
				tostring(bot:IsRooted()),
				bot:GetCurrentActionType()
			)
		)
	end
end
-- Returns desire, target, why (the caller logs it once per cast decision).
function X.ConsiderReactiveTazer()
	if not X.TazerUsable() then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local range = TazerCastRange()
	-- Self first when he is the one being hit or chased. The buff is speed plus a disarm on attackers.
	if not bot:HasModifier("modifier_techies_reactive_tazer") then
		-- Same bar as for allies: one lane harass hit was enough (36 of 55 casts last game).
		if
			HeroIsBeingHit(bot)
			and (Fu.GetHP(bot) < 0.7 or #(Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE) or {}) >= 2)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "self-hit"
		end
		if isRetreating then
			-- Below 50% HP or two chasers (game 014: 4 casts at 78-79% HP).
			local foes = Fu.GetNearbyHeroes(bot, 1400, true, BOT_MODE_NONE)
			local chasers = 0
			for _, foe in pairs(foes or {}) do
				if Fu.IsValidHero(foe) and not Fu.IsSuspiciousIllusion(foe) and Fu.IsChasingTarget(foe, bot) then
					chasers = chasers + 1
				end
			end
			if chasers >= 1 and (Fu.GetHP(bot) < 0.5 or chasers >= 2) then
				return BOT_ACTION_DESIRE_HIGH, bot, "self-chased"
			end
		end
	end
	-- Same cast works on an ally with no shard. Help the one who is fleeing (the lowest HP), then the
	-- one going in.
	local flee, initiate, fleeWhy, initiateWhy = nil, nil, nil, nil
	local allies = X.TazerIsUnitTarget() and Fu.GetNearbyHeroes(bot, range, false, BOT_MODE_NONE) or {}
	for _, ally in pairs(allies or {}) do
		if AllyCanTakeTazer(ally, range) then
			local why = AllyIsFleeing(ally)
			if why ~= nil then
				if flee == nil or Fu.GetHP(ally) < Fu.GetHP(flee) then
					flee, fleeWhy = ally, why
				end
			elseif initiate == nil then
				initiateWhy = AllyIsInitiating(ally)
				if initiateWhy ~= nil then
					initiate = ally
				end
			end
		end
	end
	-- Every ally cast keeps mana for Blast Off and his own Tazer, and none while an enemy hero is
	-- near Techies (game 122: 13 ally casts; 5 of his 7 deaths came 5-11s after a Tazer cast).
	if flee ~= nil or initiate ~= nil then
		local ok, gateWhy, spare, reserve = X.TazerAllyGate()
		if not ok then
			if flee ~= nil then
				X.LogTazerSkip(flee, fleeWhy, gateWhy, spare, reserve)
			else
				X.LogTazerSkip(initiate, initiateWhy, gateWhy, spare, reserve)
			end
			flee, initiate = nil, nil
		end
	end
	if flee ~= nil then
		return BOT_ACTION_DESIRE_HIGH, flee, fleeWhy
	end
	-- Going in: keep 25% mana for mines and Blast Off.
	if Fu.GetManaAfter(reactiveTazerAbility:GetManaCost()) < 0.25 then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	-- With Blast Off up, keep the Tazer for the combo. Spent on an ally going in or on our own
	-- approach, it was on cooldown by the time a target came into Blast Off range.
	local selfEngage = not bot:HasModifier("modifier_techies_reactive_tazer")
		and isEngaging
		and Fu.IsValidTarget(botTarget)
		and Fu.IsInRange(bot, botTarget, 1200)
		and not Fu.IsSuspiciousIllusion(botTarget)
		and Fu.GetManaAfter(reactiveTazerAbility:GetManaCost()) > 0.2
	if (initiate ~= nil or selfEngage) and X.ComboReady() then
		if DotaTime() >= (bot._tazerHeldLogAt or -999) then
			bot._tazerHeldLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-TECHIES] t=%.0f tazer-held for=%s pid=%d mp=%.2f",
					DotaTime(),
					initiate ~= nil and (string.gsub(initiate:GetUnitName(), "npc_dota_hero_", "")) or "self",
					bot:GetPlayerID(),
					Fu.GetMP(bot)
				)
			)
		end
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if initiate ~= nil then
		return BOT_ACTION_DESIRE_HIGH, initiate, initiateWhy
	end
	if selfEngage then
		return BOT_ACTION_DESIRE_HIGH, bot, "self-engage"
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end
local function TazerHost()
	if bot:HasModifier("modifier_techies_reactive_tazer") then
		return bot
	end
	local allies = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
	for _, ally in pairs(allies or {}) do
		if Fu.IsValidHero(ally) and ally:HasModifier("modifier_techies_reactive_tazer") then
			return ally
		end
	end
	return nil
end
function X.ConsiderDetonateTazer()
	if
		tazerStopAbility == nil
		or tazerStopAbility:IsNull()
		or tazerStopAbility:IsHidden()
		or not tazerStopAbility:IsFullyCastable()
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local host = TazerHost()
	if host == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Secondary cast pops the charge early and ends the speed and the disarm on attackers.
	-- Pop it at once only for two heroes in the blast; one hero waits until the buff has worked.
	local radius = reactiveTazerAbility:GetSpecialValueInt("stun_radius")
	if radius == nil or radius < 100 then
		radius = reactiveTazerAbility:GetSpecialValueInt("radius")
	end
	if radius == nil or radius < 100 then
		radius = 450
	end
	local inBlast = 0
	local foes = Fu.GetNearbyHeroes(host, radius, true, BOT_MODE_NONE)
	for _, foe in pairs(foes or {}) do
		if Fu.IsValidHero(foe) and not Fu.IsSuspiciousIllusion(foe) and not foe:IsMagicImmune() then
			inBlast = inBlast + 1
		end
	end
	local held = DotaTime() - (bot._tazerCastAt or -99)
	if inBlast >= 2 or inBlast >= 1 and held >= 1.5 then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.TazerIsUnitTarget()
	local ok, behavior = pcall(function()
		return reactiveTazerAbility:GetBehavior()
	end)
	return ok and behavior ~= nil and Fu.CheckBitfieldFlag(behavior, ABILITY_BEHAVIOR_UNIT_TARGET)
end
function X.ConsiderPlantMad()
	-- No Shard-buff check: the plant ability is found directly (see MadPlant).
	if bot:WasRecentlyDamagedByAnyHero(1.5) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- The barrel plant (Shard) found at runtime; never the passive innate (a refused order
	-- freezes him).
	local plant = X.MadPlant()
	if plant == nil then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if bot._madLoc ~= nil and DotaTime() < (bot._madUntil or 0) or X.MadDetonate() ~= nil then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = plant:GetCastRange()
	if castRange == nil or castRange < 100 then
		castRange = 450
	end
	castRange = Fu.GetProperCastRange(false, bot, castRange)
	local function Toward(unit)
		local dist = GetUnitToUnitDistance(bot, unit)
		if dist <= castRange then
			return unit:GetLocation()
		end
		if dist <= castRange + 250 then
			return Fu.Utils.GetOffsetLocationTowardsTargetLocation(
				bot:GetLocation(),
				unit:GetLocation(),
				castRange - 40
			)
		end
		return nil
	end
	-- Burst: a disabled enemy hero in reach (Blast Off stun, a teammate's stun).
	for _, foe in pairs(Fu.GetNearbyHeroes(bot, castRange + 250, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(foe) and not Fu.IsSuspiciousIllusion(foe) and Fu.IsDisabled(foe) then
			local loc = Toward(foe)
			if loc ~= nil then
				return BOT_ACTION_DESIRE_HIGH, loc
			end
		end
	end
	if
		isEngaging
		and Fu.IsValidTarget(botTarget)
		and not Fu.IsSuspiciousIllusion(botTarget)
		and GetUnitToUnitDistance(bot, botTarget) > 400
	then
		-- Where the target will be when it blows: 1s plant + 1.5s fuse.
		local loc = Toward(botTarget)
		if loc ~= nil then
			-- Where he will be when the plant lands (1s cast point); the barrel then waits until he
			-- is within 350 of it.
			if not Fu.IsDisabled(botTarget) then
				loc = botTarget:GetExtrapolatedLocation(1.1)
				if GetUnitToLocationDistance(bot, loc) > castRange then
					loc = Fu.Utils.GetOffsetLocationTowardsTargetLocation(bot:GetLocation(), loc, castRange - 40)
				end
			end
			return BOT_ACTION_DESIRE_HIGH, loc
		end
	end
	if isRetreating then
		local foes = Fu.GetNearbyHeroes(bot, 1100, true, BOT_MODE_NONE)
		for _, foe in pairs(foes or {}) do
			if
				Fu.IsValidHero(foe)
				and not Fu.IsSuspiciousIllusion(foe)
				and Fu.IsChasingTarget(foe, bot)
				and GetUnitToUnitDistance(bot, foe) > 500
			then
				local loc = Toward(foe)
				if loc ~= nil then
					return BOT_ACTION_DESIRE_HIGH, loc
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
local function PlantFailWhy()
	local why = ""
	pcall(function()
		local plantAbility = bot:GetAbilityByName("techies_mutually_assured_destruction")
		local detonateAbility = bot:GetAbilityByName("techies_focused_detonate")
		why = string.format(
			" alive=%s plantCd=%.1f det=%s/%s since=%.1f",
			tostring(bot:IsAlive()),
			plantAbility ~= nil and plantAbility:GetCooldownTimeRemaining() or -1,
			detonateAbility ~= nil and (detonateAbility:IsHidden() and "hidden" or "shown") or "none",
			detonateAbility ~= nil and tostring(detonateAbility:IsFullyCastable()) or "-",
			DotaTime() - (bot._madPlantAt or DotaTime())
		)
	end)
	return why
end
-- Detonate whenever it is shown (user call): techies_focused_detonate shows once a barrel is down,
-- so it is clicked as soon as it is castable, unless he is dead, stunned, hexed, silenced or
-- nightmared. No timer and no enemy check. A plant that never shows the detonate is logged:
-- 'not cast' when M.A.D. never went on cooldown, 'no detonate' when it did.
-- A planted M.A.D. waits for its victim (user call; datafeed Shard text: detonated manually with a
-- sub-ability, one at a time, no time limit). It used to go off as soon as the detonate button showed,
-- wherever the enemies were. Now: an enemy hero within 350 of the barrel (blast radius 400). Two
-- exceptions free the one-barrel slot: the barrel is 30s old, or Techies is more than 1500 from it
-- after 5s. No known barrel spot: as before, at once.
local MAD_TRIGGER = 350
function X.ConsiderDetonateMad()
	local now = DotaTime()
	if X.MadDetonate() ~= nil then
		if not bot:IsAlive() or bot:IsStunned() or bot:IsHexed() or bot:IsSilenced() or bot:IsNightmared() then
			return BOT_ACTION_DESIRE_NONE
		end
		bot._madBarrelAt = bot._madBarrelAt or now
		local loc = bot._madLoc
		if loc == nil then
			bot._madDetonateWhy = "no-spot"
			return BOT_ACTION_DESIRE_HIGH
		end
		for _, enemy in pairs(Fu.GetEnemiesNearLoc(loc, MAD_TRIGGER) or {}) do
			if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
				bot._madDetonateWhy = "enemy-in"
				return BOT_ACTION_DESIRE_HIGH
			end
		end
		local age = now - bot._madBarrelAt
		if age > 30 then
			bot._madDetonateWhy = "stale"
			return BOT_ACTION_DESIRE_HIGH
		end
		if age > 5 and GetUnitToLocationDistance(bot, loc) > 1500 then
			bot._madDetonateWhy = "left-behind"
			return BOT_ACTION_DESIRE_HIGH
		end
		return BOT_ACTION_DESIRE_NONE
	end
	bot._madBarrelAt = nil
	if bot._madLoc ~= nil and now - (bot._madPlantAt or now) > 3.5 then
		local plantAbility = bot:GetAbilityByName("techies_mutually_assured_destruction")
		local cast = plantAbility ~= nil and plantAbility:GetCooldownTimeRemaining() > 0
		X.LogTechies(
			"mad-plant-failed (" .. (cast and "no detonate" or "not cast") .. ")" .. PlantFailWhy(),
			0,
			bot._madLoc
		)
		bot._madLoc = nil
		bot._madDetonateAt = nil
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Returns desire, location, and why: channel, fight, chase, initiate, last-stand, escape.
-- Soul Ring (costs 170 HP, gives 170 mana for 10s) right before an engaging Blast Off (never to escape) when his
-- mana is short of Blast Off + Tazer + one mine (BlastRules.SoulRingNeeded, game 216 fix), and only if HP stays safe
-- after both the ring and Blast Off's own cost (a share of current HP): early on that pair would drop him into a TP
-- home.
function X.ConsiderSoulRingForBlast()
	local slot = bot:FindItemSlot("item_soul_ring")
	if slot < 0 or slot > 5 then
		return false
	end
	local ring = bot:GetItemInSlot(slot)
	if ring == nil or not ring:IsFullyCastable() then
		return false
	end
	-- Only when the ring makes Blast Off affordable, and only when the mana is short of the blast and its follow-up
	-- (game 216: a ring before every engaging blast, at any mana, cost him 170 HP right before he landed).
	local cost = blastOffAbility:GetManaCost()
	local mana = bot:GetMana()
	if mana + 170 < cost then
		return false
	end
	local short, need = X.SoulRingManaShort(cost)
	if not short then
		return false
	end
	local desire, loc, why = X.ConsiderBlastOff(true)
	if desire <= 0 or why == "escape" then
		return false
	end
	local pct = blastOffAbility:GetSpecialValueInt("hp_cost")
	if pct == nil or pct <= 0 then
		pct = 20
	end
	local after = (bot:GetHealth() - 170) * (1 - pct / 100)
	local ok = after >= 0.4 * bot:GetMaxHealth() and after >= 300
	if DotaTime() >= (bot._soulRingLogAt or -999) then
		bot._soulRingLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies soul-ring %s for=blast-%s hpAfter=%.0f max=%.0f mana=%.0f cost=%.0f need=%.0f short=%.0f",
				DotaTime(),
				ok and "used" or "skipped-hp",
				tostring(why),
				after,
				bot:GetMaxHealth(),
				mana,
				cost,
				need,
				math.ceil(need - mana)
			)
		)
	end
	if not ok then
		return false
	end
	bot:Action_UseAbility(ring)
	return true
end
-- Whether his mana is short of Blast Off (cost) + the Tazer (when trained, shown and off cooldown) + one Proximity Mine
-- (when trained with a charge): BlastRules.SoulRingNeeded. The Tazer is read without IsFullyCastable, which is false
-- when the mana is short. Returns short, need.
function X.SoulRingManaShort(cost)
	local tazer = 0
	if
		reactiveTazerAbility:IsTrained()
		and not reactiveTazerAbility:IsHidden()
		and reactiveTazerAbility:GetCooldownTimeRemaining() <= 0
	then
		tazer = reactiveTazerAbility:GetManaCost()
	end
	local mine = 0
	if proximityMinesAbility:IsTrained() and not proximityMinesAbility:IsHidden() and X.MineCharges() >= 1 then
		mine = proximityMinesAbility:GetManaCost()
	end
	return BlastRules.SoulRingNeeded({ mana = bot:GetMana(), blast = cost, tazer = tazer, mine = mine })
end
-- ignoreMana: judge the situation as if the mana were there (used to decide on Soul Ring).
-- What the Blast Off combo deals to one hero (all magical, game files): Blast Off, plus Sticky Bomb
-- when it is ready and there is mana for it after the blast, plus up to 2 Land Mines (the landing
-- triangle; charges and mana permitting). User call: Techies only blasts in to start a fight when
-- this kills someone; otherwise he keeps throwing Sticky Bombs (late game he blasted onto full-HP
-- tanks and died).
function X.ComboDamage()
	local dmg = blastOffAbility:GetSpecialValueInt("damage")
	local mana = bot:GetMana() - blastOffAbility:GetManaCost()
	if
		stickyBombAbility:IsTrained()
		and stickyBombAbility:IsFullyCastable()
		and mana >= stickyBombAbility:GetManaCost()
	then
		dmg = dmg + stickyBombAbility:GetSpecialValueInt("damage")
		mana = mana - stickyBombAbility:GetManaCost()
	end
	if proximityMinesAbility:IsTrained() and not proximityMinesAbility:IsHidden() then
		local cost = proximityMinesAbility:GetManaCost()
		local mines = math.min(X.MineCharges(), 2, cost > 0 and math.floor(mana / cost) or 2)
		dmg = dmg + math.max(0, mines) * proximityMinesAbility:GetSpecialValueInt("damage")
	end
	return dmg
end
-- Allied heroes who can follow up on the target: within 1200 of him, alive, not illusions, not
-- retreating, 30%+ HP. Each counts as 15% of his max HP on top of the combo (user call: alone the
-- combo must kill, with allies near Techies can start a fight that they finish).
local FOLLOW_UP_SHARE = 0.15
function X.FollowUpAllies(target)
	local count = 0
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
		if
			ally ~= bot
			and Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(ally, target) <= 1200
			and Fu.GetHP(ally) >= 0.3
			and not Fu.IsRetreating(ally)
		then
			count = count + 1
		end
	end
	return math.min(count, 4)
end
function X.ComboKills(target)
	if not Fu.IsValidHero(target) then
		return false
	end
	local dealt = target:GetActualIncomingDamage(X.ComboDamage(), DAMAGE_TYPE_MAGICAL)
	local followUp = X.FollowUpAllies(target) * FOLLOW_UP_SHARE * target:GetMaxHealth()
	return dealt + followUp >= target:GetHealth()
end
-- The combo kills the target on its own, with no follow-up share (BlastRules.Fight: the team-fight blast may go
-- outnumbered then, a trade at least).
function X.ComboKillsAlone(target)
	if not Fu.IsValidHero(target) then
		return false
	end
	return target:GetActualIncomingDamage(X.ComboDamage(), DAMAGE_TYPE_MAGICAL) >= target:GetHealth()
end
-- The kill estimate behind a team-fight blast that went in outnumbered (2026-12-25 decision, #376), for the blast
-- line: the hero the combo kills on its own, the combo's damage (estCombo=, X.ComboDamage), what he takes of it after
-- his magic resistance (estDmg=, the number the estimate compared) and his HP at that moment (estHp=). target nil (the
-- exception was not used): `-` for each.
function X.KillEstimateNote(target)
	if not Fu.IsValidHero(target) then
		return " killEst=- estCombo=- estDmg=- estHp=-"
	end
	local combo = X.ComboDamage()
	return string.format(
		" killEst=%s estCombo=%d estDmg=%d estHp=%d",
		(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
		combo,
		target:GetActualIncomingDamage(combo, DAMAGE_TYPE_MAGICAL),
		target:GetHealth()
	)
end
-- The landing check of the two kill branches (BlastRules.Fight, game 216 fix): not while retreating, no healthy enemy
-- tower, and our side within 600 of the landing (Techies counted) at least theirs within 1200. branch: fight, chase or
-- initiate. killsAlone: the hero the combo kills on its own (team-fight branch), or nil: it lets the blast go in
-- outnumbered, down to side BlastRules.FIGHT_ALONE_SIDE. Returns true and sets the blast line's note (near= enemies=
-- side= alone= towerDist=) and, for the team-fight branch, the kill estimate printed after it (bot._blastEst, kept
-- apart so the line's 5 s mute does not read the changing HP); a skip logs [SHy-TECHIES] techies blast-skip
-- why=fight-* | engage-* (retreat, tower, outnumbered) kind=<branch> once per 10 s per reason.
function X.FightGate(landing, branch, killsAlone)
	local _, enemies = X.BlastSideCounts(landing)
	local near = X.AlliesNearLanding(landing, BlastRules.FIGHT_ALLY_RADIUS)
	local tower, towerDist = X.NearestEnemyTower(landing)
	local alone = killsAlone ~= nil and killsAlone ~= false
	local ok, why, lifted = BlastRules.Fight({
		branch = branch,
		retreating = isRetreating == true,
		towerDist = tower ~= nil and towerDist or nil,
		towerHp = tower ~= nil and Fu.GetHP(tower) or nil,
		near = near,
		enemies = enemies,
		killsAlone = alone,
	})
	local note = string.format(
		" near=%d enemies=%d side=%d alone=%s towerDist=%.0f towerHp=%.2f",
		near,
		enemies,
		near + 1 - enemies,
		tostring(alone),
		tower ~= nil and towerDist or -1,
		tower ~= nil and Fu.GetHP(tower) or -1
	)
	if ok then
		bot._blastNote = note
		if branch == "fight" then
			bot._blastEst = X.KillEstimateNote(lifted and killsAlone or nil)
		end
		return true
	end
	bot._blastFightLogAt = bot._blastFightLogAt or {}
	if DotaTime() >= (bot._blastFightLogAt[why] or -99) + 10 then
		bot._blastFightLogAt[why] = DotaTime()
		pcall(
			print,
			string.format("[SHy-TECHIES] t=%.0f techies blast-skip why=%s kind=%s%s", DotaTime(), why, branch, note)
		)
	end
	return false
end
-- Enemies under our Winter Wyvern's Winter's Curse take no damage from us. Valve datafeed hero_id=112
-- (winter_wyvern_winters_curse): "The frozen ally and those cursed to attack their ally are immune to all damage
-- from their enemies with the exception of damage from Winter Wyvern". Live game t=2806: Techies blasted onto the
-- cursed enemies for nothing.
function X.IsCursedByWyvern(unit)
	return unit ~= nil
		and (
			unit:HasModifier("modifier_winter_wyvern_winters_curse")
			or unit:HasModifier("modifier_winter_wyvern_winters_curse_aura")
		)
end
-- A hero list split into the ones a blast or bomb can damage and the first one under Winter's Curse (for the
-- skip log).
function X.SplitCursedHeroes(units)
	local usable, cursed = {}, nil
	for _, unit in pairs(units or {}) do
		if X.IsCursedByWyvern(unit) then
			cursed = cursed or unit
		else
			usable[#usable + 1] = unit
		end
	end
	return usable, cursed
end
function X.LogBlastSkip(target, why)
	if DotaTime() < (bot._blastSkipLogAt or -99) + 10 or target == nil then
		return
	end
	bot._blastSkipLogAt = DotaTime()
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f blast-skip why=%s target=%s combo=%d dealt=%d allies=%d hp=%d/%d",
			DotaTime(),
			why,
			(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			X.ComboDamage(),
			target:GetActualIncomingDamage(X.ComboDamage(), DAMAGE_TYPE_MAGICAL),
			X.FollowUpAllies(target),
			target:GetHealth(),
			target:GetMaxHealth()
		)
	)
end
-- Our heroes near a landing spot, Techies counted (he lands there), and the enemy heroes near it.
function X.BlastSideCounts(landing)
	local allies = 1
	for _, ally in pairs(Fu.GetAlliesNearLoc(landing, 1200) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			allies = allies + 1
		end
	end
	local enemies = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(landing, 1200) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemies = enemies + 1
		end
	end
	return allies, enemies
end
-- The nearest alive enemy tower to a spot and its distance (nil, math.huge when none).
function X.NearestEnemyTower(landing)
	local nearest, nearestDist = nil, math.huge
	for _, towerId in ipairs(Fu.Site.nTowerList or {}) do
		local tower = GetTower(GetOpposingTeam(), towerId)
		if tower ~= nil and Fu.IsValidBuilding(tower) then
			local dist = GetUnitToLocationDistance(tower, landing)
			if dist < nearestDist then
				nearest, nearestDist = tower, dist
			end
		end
	end
	return nearest, nearestDist
end
-- True when a landing is within 900 of a healthy enemy tower (BlastRules.TowerBlocks): the save and initiate-2
-- branches skip it. The tower below 25% HP or 3+ of our heroes near the landing (allies, Techies counted: the save
-- branch counts them within 600 since game 216) lift the block; with lowOnly (initiate-2, game 138 fix) only the low
-- tower does.
-- Logs [SHy-TECHIES] blast-skip why=enemy-tower branch=... towerDist=... (throttled like the other blast-skip lines).
function X.BlastUnderEnemyTower(landing, allies, branch, lowOnly)
	local nearest, nearestDist = X.NearestEnemyTower(landing)
	if nearest == nil then
		return false
	end
	local blocked = BlastRules.TowerBlocks({
		towerDist = nearestDist,
		towerHp = Fu.GetHP(nearest),
		allies = allies,
		lowOnly = lowOnly,
	})
	if blocked and DotaTime() >= (bot._blastTowerLogAt or -99) + 10 then
		bot._blastTowerLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies blast-skip why=enemy-tower branch=%s towerDist=%.0f towerHp=%.2f allies=%d",
				DotaTime(),
				branch,
				nearestDist,
				Fu.GetHP(nearest),
				allies
			)
		)
	end
	return blocked
end
-- Blast Off to save an ally (BlastRules.Save): an allied hero under 60% HP or disabled, hit by enemy
-- heroes, and a landing that stuns 1+ of them (2 when they stand close). Returns the landing or nil.
-- Sparring game t=2065-2071: Viper rooted at 0.65, hit by Beastmaster and Earthshaker; the blast was
-- skipped (no kill) and Viper died 2v2.
function X.ConsiderBlastSave(castRange, radius)
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local hitters = {}
			local cursedHitter = nil
			for _, foe in pairs(Fu.GetNearbyHeroes(ally, 900, true, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(foe)
					and not Fu.IsSuspiciousIllusion(foe)
					and Fu.CanCastOnNonMagicImmune(foe)
					and (
						foe:GetAttackTarget() == ally
						or Fu.IsChasingTarget(foe, ally)
						or ally:WasRecentlyDamagedByAnyHero(1.5) and GetUnitToUnitDistance(foe, ally) <= 600
					)
				then
					-- A cursed foe cannot damage the ally and takes no damage from the blast: no save.
					if X.IsCursedByWyvern(foe) then
						cursedHitter = cursedHitter or foe
					else
						hitters[#hitters + 1] = foe
					end
				end
			end
			if #hitters == 0 and cursedHitter ~= nil then
				X.LogBlastSkip(cursedHitter, "cursed")
			end
			if #hitters >= 1 then
				-- Two hitters close together: their center; else the nearest one in range.
				local landing = nil
				if #hitters >= 2 then
					local center = Fu.GetCenterOfUnits(hitters)
					if GetUnitToLocationDistance(bot, center) <= castRange then
						landing = center
					end
				end
				if landing == nil then
					local best = nil
					for _, foe in ipairs(hitters) do
						if
							GetUnitToUnitDistance(bot, foe) <= castRange
							and (best == nil or GetUnitToUnitDistance(bot, foe) < GetUnitToUnitDistance(bot, best))
						then
							best = foe
						end
					end
					landing = best ~= nil and best:GetLocation() or nil
				end
				if landing ~= nil then
					local caught = 0
					for _, foe in ipairs(hitters) do
						if GetUnitToLocationDistance(foe, landing) <= radius * 0.8 then
							caught = caught + 1
						end
					end
					local allies, enemies = X.BlastSideCounts(landing)
					-- Game 216 fix: only our heroes within 600 of the landing (Techies counted) lift the tower block;
					-- t=1250 five within 1200 lifted it under a 34% T1, and Puck and Techies died.
					local towerAllies = X.AlliesNearLanding(landing, BlastRules.FIGHT_ALLY_RADIUS) + 1
					local ok = not X.BlastUnderEnemyTower(landing, towerAllies, "save")
					ok = ok
						and BlastRules.Save({
							techiesHp = hpRatio or Fu.GetHP(bot),
							allyHp = Fu.GetHP(ally),
							allyDisabled = Fu.IsDisabled(ally) or ally:IsRooted(),
							hitters = #hitters,
							caught = caught,
							allyDist = GetUnitToLocationDistance(ally, landing),
							allies = allies,
							enemies = enemies,
						})
					if ok then
						bot._blastNote = string.format(
							" ally=%s enemiesIn=%d allies=%d enemies=%d towerAllies=%d",
							(string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
							caught,
							allies,
							enemies,
							towerAllies
						)
						return landing
					end
				end
			end
		end
	end
	return nil
end
-- Blast Off onto two enemy heroes without a kill (BlastRules.Initiate2) when our heroes near them,
-- Techies counted, are at least as many as theirs. Returns the landing or nil.
function X.ConsiderBlastInitiate2(castRange, radius)
	local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
	if aoe == nil or aoe.targetloc == nil or (aoe.count or 0) < 2 then
		return nil
	end
	local landing = aoe.targetloc
	local usable, cursed = X.SplitCursedHeroes(Fu.GetEnemiesNearLoc(landing, radius * 0.8))
	local hittable = {}
	for _, enemy in pairs(usable) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) and Fu.CanCastOnNonMagicImmune(enemy) then
			hittable[#hittable + 1] = enemy
		end
	end
	if #hittable < 2 then
		if cursed ~= nil and (aoe.count or 0) >= 2 then
			X.LogBlastSkip(cursed, "cursed")
		end
		return nil
	end
	if Fu.IsLocationInChrono(landing) then
		return nil
	end
	-- Aim at the center of the heroes the blast can damage: the AoE center may sit on cursed ones.
	local center = Fu.GetCenterOfUnits(hittable)
	if GetUnitToLocationDistance(bot, center) <= castRange then
		landing = center
	end
	local allies, enemies = X.BlastSideCounts(landing)
	-- Game 138 fix: only a low tower lifts the block here, never our numbers.
	if X.BlastUnderEnemyTower(landing, allies, "initiate-2", true) then
		return nil
	end
	local near = X.AlliesNearLanding(landing, BlastRules.INITIATE2_ALLY_RADIUS)
	local ok, why = BlastRules.Initiate2({
		techiesHp = hpRatio or Fu.GetHP(bot),
		enemiesIn = #hittable,
		near = near,
		enemies = enemies,
	})
	if not ok then
		if why == "outnumbered" and DotaTime() >= (bot._initiate2SkipLogAt or -99) + 10 then
			bot._initiate2SkipLogAt = DotaTime()
			pcall(
				print,
				string.format(
					"[SHy-TECHIES] t=%.0f techies blast-skip why=initiate2-outnumbered enemiesIn=%d near=%d enemies=%d lead=%d allies=%d",
					DotaTime(),
					#hittable,
					near,
					enemies,
					near - enemies,
					allies
				)
			)
		end
		return nil
	end
	-- allies= is the old count (within 1200, Techies counted); near= (within 600, Techies not counted) and lead=
	-- (near - enemies) are what the rule reads.
	bot._blastNote = string.format(
		" ally=- enemiesIn=%d allies=%d enemies=%d near=%d lead=%d",
		#hittable,
		allies,
		enemies,
		near,
		near - enemies
	)
	return landing
end
-- Our other heroes within radius of a landing spot, Techies not counted (BlastRules.Initiate2).
function X.AlliesNearLanding(landing, radius)
	local near = 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(landing, radius) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			near = near + 1
		end
	end
	return near
end
-- The spot a team-fight or channel Blast Off is ordered at (BlastRules.AimDistance): the wanted one when he can cast at
-- it from where he stands, else the point in range on the line to it. Returns the spot, and true when it was pulled in
-- (the caller then checks who the blast still catches there).
function X.BlastAimSpot(wanted, castRange)
	local dist = GetUnitToLocationDistance(bot, wanted)
	local aim = BlastRules.AimDistance(dist, castRange)
	if aim >= dist then
		return wanted, false
	end
	return Fu.Site.GetXUnitsTowardsLocation(bot, wanted, aim), true
end
-- The team-fight blast's landing and the heroes it catches there: the middle of the group the area search found, and
-- the group. A middle he cannot cast at from where he stands is pulled in (X.BlastAimSpot), and the group is then the
-- heroes near that spot. Returns nil when fewer than two are caught.
function X.TeamFightLanding(searchRange, castRange, radius)
	local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), searchRange, radius, 0, 0)
	local found = Fu.GetEnemiesNearLoc(aoe.targetloc, radius * 0.8)
	local caught, cursed = X.SplitCursedHeroes(found)
	if #caught < 2 then
		if #found >= 2 and cursed ~= nil then
			X.LogBlastSkip(cursed, "cursed")
		end
		return nil
	end
	local landing, pulled = X.BlastAimSpot(Fu.GetCenterOfUnits(caught), castRange)
	if pulled then
		local first = caught[1]
		caught = X.SplitCursedHeroes(Fu.GetEnemiesNearLoc(landing, radius * 0.8))
		if #caught < 2 then
			X.LogBlastSkip(first, "fight-far")
			return nil
		end
	end
	return landing, caught
end
-- Blast Off onto a channelling enemy hero, any channel, when the landing is safe (BlastRules.Channel). The landing is
-- on him, or as near as Techies can cast from where he stands (X.BlastAimSpot): a channeller stands still, so the blast
-- still catches him from a spot that was pulled in. Returns the landing or nil; a skip logs [SHy-TECHIES] techies
-- blast-skip why=channel-tower|channel-outnumbered (once per 10 s per reason).
function X.ConsiderBlastChannel(enemyHero, castRange, radius)
	local landing = X.BlastAimSpot(enemyHero:GetLocation(), castRange)
	if GetUnitToLocationDistance(enemyHero, landing) > radius * 0.8 then
		return nil
	end
	local abilityName = nil
	local okName, activeName = pcall(function()
		local active = enemyHero:GetCurrentActiveAbility()
		if active ~= nil and not active:IsNull() then
			return active:GetName()
		end
		return nil
	end)
	if okName then
		abilityName = activeName
	end
	local worth = BlastRules.ChannelWorth(Fu.IsEnemyTeleporting(enemyHero), abilityName)
	local allies, enemies = X.BlastSideCounts(landing)
	local tower, towerDist = X.NearestEnemyTower(landing)
	local ok, why = BlastRules.Channel({
		towerDist = tower ~= nil and towerDist or nil,
		towerHp = tower ~= nil and Fu.GetHP(tower) or nil,
		allies = allies,
		enemies = enemies,
		-- The combo estimate only when it can change the answer.
		kills = enemies > allies and X.ComboKills(enemyHero),
	})
	local abilityText = abilityName or "nil"
	if ok then
		bot._blastNote = string.format(
			" target=%s ability=%s worth=%s allies=%d enemies=%d",
			(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", "")),
			abilityText,
			worth,
			allies,
			enemies
		)
		return landing
	end
	bot._blastChannelLogAt = bot._blastChannelLogAt or {}
	if DotaTime() >= (bot._blastChannelLogAt[why] or -99) + 10 then
		bot._blastChannelLogAt[why] = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies blast-skip why=%s target=%s ability=%s worth=%s towerDist=%.0f allies=%d enemies=%d",
				DotaTime(),
				why,
				(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", "")),
				abilityText,
				worth,
				tower ~= nil and towerDist or -1,
				allies,
				enemies
			)
		)
	end
	return nil
end
function X.ConsiderBlastOff(ignoreMana)
	local ready = ignoreMana and blastOffAbility:IsTrained() and blastOffAbility:GetCooldownTimeRemaining() <= 0
		or blastOffAbility:IsFullyCastable()
	if not ready or blastOffAbility:IsHidden() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- #348: Blast Off is ROOT_DISABLES (npc_dota_hero_techies.txt), and a leash blocks it too: under Dream Coil the
	-- engine refused it "while rooted" every think though IsRooted() read false (live game 3f2b3ab, t=2157-2159).
	-- Before the Soul Ring caller (ignoreMana) spends HP on it.
	local blockedWhy = Fu.RootedOrLeashedWhy(bot)
	if blockedWhy ~= nil then
		Fu.LogLeashSkip(bot, "techies_suicide", blockedWhy)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, blastOffAbility:GetCastRange())
	local castPoint = blastOffAbility:GetCastPoint()
	local radius = blastOffAbility:GetSpecialValueInt("radius")
	local flightDuration = blastOffAbility:GetSpecialValueFloat("duration")
	-- The real cast range and radius (datafeed: 1000 and 400). The save and initiate-2 branches look no farther, and
	-- the team-fight and channel landings stay inside it (X.BlastAimSpot). The engage branch may still walk in.
	local exactRange = blastOffAbility:GetCastRange()
	if exactRange == nil or exactRange < 100 then
		exactRange = 1000
	end
	local blastRadius = (radius ~= nil and radius >= 100) and radius or 400
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(enemiesInRange) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			-- Stop any channel when the landing is safe (BlastRules.Channel, #376 game 132, maintainer 2026-12-13): no
			-- healthy enemy tower, and not outnumbered there (1v1 allowed) unless the combo kills him. A skip goes on
			-- to the other branches.
			if enemyHero:IsChanneling() then
				if X.IsCursedByWyvern(enemyHero) then
					X.LogBlastSkip(enemyHero, "cursed")
				else
					local channelAt = X.ConsiderBlastChannel(enemyHero, exactRange, blastRadius)
					if channelAt ~= nil then
						return BOT_ACTION_DESIRE_HIGH, channelAt, "channel"
					end
				end
			end
		end
	end
	bot._blastNote = nil
	bot._blastEst = nil
	local saveAt = X.ConsiderBlastSave(exactRange, blastRadius)
	if saveAt ~= nil then
		return BOT_ACTION_DESIRE_HIGH, saveAt, "save"
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local landing, enemiesInRadius = X.TeamFightLanding(castRange, exactRange, blastRadius)
		if landing ~= nil and not Fu.IsLocationInChrono(landing) then
			local kills = false
			for _, enemy in pairs(enemiesInRadius) do
				if X.ComboKills(enemy) then
					kills = true
					break
				end
			end
			if kills then
				-- Game 216 fix: the landing check (BlastRules.Fight). 9 of 11 team-fight and engage blasts were
				-- followed by his death within 10 s, 7 of them team-fight blasts; t=1413 from retreat mode under a 26%
				-- T1 with no ally near. A skip goes on to the other branches (their own gates) and the escape.
				-- alone: the first hero the combo kills with no follow-up share. It lets the blast go in outnumbered, but
				-- no lower than side -2 (BlastRules.FIGHT_ALONE_SIDE, 2026-12-25 decision), and the blast line names
				-- him with the estimate (X.KillEstimateNote).
				local alone = nil
				for _, enemy in pairs(enemiesInRadius) do
					if X.ComboKillsAlone(enemy) then
						alone = enemy
						break
					end
				end
				if X.FightGate(landing, "fight", alone) then
					return BOT_ACTION_DESIRE_HIGH, landing, "fight"
				end
			else
				X.LogBlastSkip(enemiesInRadius[1], "fight-no-kill")
			end
		end
	end
	-- Two heroes in the radius and our side not outnumbered: blast even without a kill.
	if not isRetreating then
		local initiateAt = X.ConsiderBlastInitiate2(exactRange, blastRadius)
		if initiateAt ~= nil then
			return BOT_ACTION_DESIRE_HIGH, initiateAt, "initiate-2"
		end
	end
	if isEngaging and Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, castRange) then
		if X.IsCursedByWyvern(botTarget) then
			X.LogBlastSkip(botTarget, "cursed")
		elseif not X.ComboKills(botTarget) then
			X.LogBlastSkip(botTarget, "no-kill")
		end
	end
	if isEngaging then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not X.IsCursedByWyvern(botTarget)
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and X.ComboKills(botTarget)
		then
			-- In the laning stage any enemy tower within 700 of the target blocks. Then the landing check
			-- (BlastRules.Fight, game 216 fix): it replaced a count of our heroes within 1200 of the target (t=1351: he
			-- blasted in with nobody of ours within 600, against 3, and died at 1353), and adds the tower check
			-- outside the laning stage.
			local delay = castPoint + flightDuration
			local targetTowers = botTarget:GetNearbyTowers(700, false)
			local targetUnderTower = Fu.IsInLaningPhase() and enemiesInRange ~= nil and #targetTowers >= 1
			if not targetUnderTower then
				local landing, why
				if Fu.IsChasingTarget(bot, botTarget) then
					landing, why = botTarget:GetExtrapolatedLocation(delay), "chase"
				else
					local nearby = X.SplitCursedHeroes(Fu.GetEnemiesNearLoc(botTarget:GetLocation(), radius))
					landing = #nearby >= 1 and Fu.GetCenterOfUnits(nearby) or botTarget:GetLocation()
					why = "initiate"
				end
				if X.FightGate(landing, why, nil) then
					return BOT_ACTION_DESIRE_HIGH, landing, why
				end
			end
		end
	end
	if isRetreating then
		local chasers, cursedChaser = X.SplitCursedHeroes(Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE))
		for _, enemyHero in pairs(chasers) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsSuspiciousIllusion(enemyHero)
			then
				local alliesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				if
					alliesNearEnemy ~= nil
					and enemiesNearEnemy ~= nil
					and (#enemiesNearEnemy > #alliesNearEnemy or bot:WasRecentlyDamagedByAnyHero(2))
				then
					-- Game 031, 6:59: low and chased, he blasted onto the chaser (last-stand) and stayed
					-- in the fight. Run away (user call); onto the chaser only when the blast kills him.
					if
						Fu.CanCastOnNonMagicImmune(enemyHero)
						and Fu.CanKillTarget(
							enemyHero,
							blastOffAbility:GetSpecialValueInt("damage"),
							DAMAGE_TYPE_MAGICAL
						)
					then
						return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation(), "last-stand"
					else
						return BOT_ACTION_DESIRE_HIGH,
							Fu.Site.GetXUnitsTowardsLocation(
								bot,
								Fu.GetTeamFountain(),
								BlastRules.EscapeDistance(exactRange)
							),
							"escape"
					end
				end
			end
		end
		if #chasers == 0 and cursedChaser ~= nil then
			X.LogBlastSkip(cursedChaser, "cursed")
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- Minefield Sign (Scepter). 7.42 game files: cast range 10 (planted where Techies stands), cast point 1.25s,
-- cooldown 60s, aura_radius 1000 (mines inside deal 15% more damage), lasts 240s. The old code re-rolled a random spot
-- up to 3100 away every think, so he walked to a new point each think and never planted it (#48). Now the spot is the
-- middle of the biggest group of his mines (3 or more within the aura) within 1600 of him, kept until planted or 20s.
-- Datafeed hero_id=105 (2026-11-25): techies_minefield_sign ability_is_granted_by_scepter=true, max_level 1, cast range
-- 10, cast point 1.25, cooldown 60, lifetime 240; only one sign at a time, and it is destroyed after its 10s minefield.
-- Game 084: no spot line in 27 minutes with Scepter, while the post-blast sign (same hidden/castable checks) passed 7
-- times (ordered; two sign units in the console), so the ability was there. `minefield-sign-skip` says which
-- check stops this rule.
function X.ConsiderMineFieldSign()
	-- Minefield Sign stays hidden without Scepter but still reports castable. Ordering it
	-- then is refused by the server and freezes Techies in place every think.
	if
		not proximityMinesAbility:IsTrained()
		or minefieldSignAbility:IsHidden()
		or not minefieldSignAbility:IsFullyCastable()
	then
		if bot._signSpot ~= nil and minefieldSignAbility:GetCooldownTimeRemaining() > 0 then
			X.LogTechies("minefield-sign-placed why=standing", bot._signSpot.mines, bot:GetLocation())
			bot._lastSign = { location = bot:GetLocation(), untilTime = DotaTime() + 240 }
			bot._signSpot = nil
		end
		local why = "not-castable"
		if not proximityMinesAbility:IsTrained() then
			why = "mines-untrained"
		elseif minefieldSignAbility:IsHidden() then
			why = "hidden"
		elseif minefieldSignAbility:GetCooldownTimeRemaining() > 0 then
			why = "cooldown"
		end
		X.LogSignSkip(why)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- Not while retreating or with an enemy hero near him: the cast point is 1.25s.
	local retreating = Fu.IsRetreating(bot)
	local enemiesNear = #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
	local busy = retreating or enemiesNear > 0
	local held = bot._signSpot
	if held ~= nil then
		if not busy and DotaTime() < held.untilTime and #Fu.GetEnemiesNearLoc(held.location, 1200) == 0 then
			return BOT_ACTION_DESIRE_HIGH, held.location
		end
		X.LogTechies("minefield-sign-drop", held.mines, held.location)
		bot._signSpot = nil
	end
	if busy then
		X.LogSignSkip(retreating and "retreating" or "enemy-near", string.format(" enemies=%d", enemiesNear))
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if DotaTime() < (bot._signSearchAt or -999) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	bot._signSearchAt = DotaTime() + 2
	local auraRadius = minefieldSignAbility:GetSpecialValueInt("aura_radius")
	if auraRadius <= 0 then
		auraRadius = 1000
	end
	local mines = Fu.GetTechiesMinesInLoc(bot:GetLocation(), 1600)
	local best, bestCount, biggest = nil, 2, 0
	for _, mine in ipairs(mines) do
		local group = {}
		for _, other in ipairs(mines) do
			if GetUnitToUnitDistance(mine, other) <= auraRadius then
				group[#group + 1] = other
			end
		end
		biggest = math.max(biggest, #group)
		if #group > bestCount then
			best, bestCount = group, #group
		end
	end
	local mineCounts = string.format(" near=%d cluster=%d all=%d", #mines, biggest, #Fu.GetTechiesMines())
	if best == nil then
		X.LogSignSkip("few-mines", mineCounts)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local location = Fu.GetCenterOfUnits(best)
	if not IsLocationPassable(location) then
		location = best[1]:GetLocation()
	end
	if #Fu.GetEnemiesNearLoc(location, 1200) > 0 then
		X.LogSignSkip("enemy-at-spot", mineCounts)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- His last sign lasts 240s (game files): no second one over the same mines while it stands.
	local last = bot._lastSign
	if
		last ~= nil
		and DotaTime() < last.untilTime
		and Fu.GetLocationToLocationDistance(last.location, location) < auraRadius
	then
		X.LogSignSkip("recent-sign", mineCounts)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	bot._signSpot = { location = location, mines = bestCount, untilTime = DotaTime() + 20 }
	X.LogTechies("minefield-sign-spot", bestCount, location)
	return BOT_ACTION_DESIRE_HIGH, location
end
-- Proximity Mines is charge based: AbilityCharges 3 (+1 talent), AbilityChargeRestoreTime 14/13/12, AbilityCooldown
-- 0.25 between two mines, AbilityCastPoint 0.0 (game files: local/game-data/2026-12-11/scripts/npc/heroes/
-- npc_dota_hero_techies.txt, techies_land_mines). Charges left from the shared tracker (the API has no ability-charge
-- read), or 3 before it has a count. Every order passes MineRules.CanOrder (no order while the 0.25 s runs).
function X.MineCharges()
	return ChargeTracker.Count(bot, proximityMinesAbility) or 3
end
-- What stands around a triangle, read once per triangle (the old check read the trees, mines and buildings again for
-- every spot it tried). Returns a function(x, y) for MineRules.TriangleSpots: nil when a mine can go there, else why:
-- impassable (IsLocationPassable covers cliffs and map objects), mine (one of his within Techies.nMinMineDistance,
-- the 350 placement_radius), tree (within 120) or building (within 250). The 120 and 250 are older bot rules, not
-- game values (unverified).
function X.MineSpotCheck(center, radius)
	local reach = radius + 70
	local mines, trees, buildings = {}, {}, {}
	local mineReach = reach + Techies.nMinMineDistance
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		if
			unit ~= nil
			and not unit:IsNull()
			and Techies.IsMines(unit)
			and GetUnitToLocationDistance(unit, center) <= mineReach
		then
			mines[#mines + 1] = unit:GetLocation()
		end
	end
	local treeReach = math.min(1600, GetUnitToLocationDistance(bot, center) + reach + 120)
	for _, tree in pairs(bot:GetNearbyTrees(treeReach) or {}) do
		local treeLocation = GetTreeLocation(tree)
		if treeLocation ~= nil then
			trees[#trees + 1] = treeLocation
		end
	end
	for _, list in ipairs({ UNIT_LIST_ALLIED_BUILDINGS, UNIT_LIST_ENEMY_BUILDINGS }) do
		for _, building in pairs(GetUnitList(list) or {}) do
			if
				building ~= nil
				and not building:IsNull()
				and GetUnitToLocationDistance(building, center) < reach + 250
			then
				buildings[#buildings + 1] = building:GetLocation()
			end
		end
	end
	local function near(list, x, y, dist, inclusive)
		local limit = dist * dist
		for _, loc in ipairs(list) do
			local d = (loc.x - x) ^ 2 + (loc.y - y) ^ 2
			if d < limit or (inclusive and d == limit) then
				return true
			end
		end
		return false
	end
	return function(x, y)
		if not IsLocationPassable(Vector(x, y, center.z)) then
			return "impassable"
		end
		if near(mines, x, y, Techies.nMinMineDistance, true) then
			return "mine"
		end
		if near(trees, x, y, 120, false) then
			return "tree"
		end
		if near(buildings, x, y, 250, false) then
			return "building"
		end
		return nil
	end
end
-- Three spots 120 degrees apart around center (MineRules.TriangleSpots): at radius 210 they sit ~364 apart, past the
-- 350 minimum mine spacing, and the target in the middle is near full damage from each. A blocked spot (tree,
-- building, cliff, a mine of his) is tried turned, shorter or longer (MineRules.SpotCandidates).
-- The first vertex faces Techies (MineRules.StartAngle) and the spots come back nearest-first, so
-- spots[1] is the mine he can plant without walking past the center (it used to start at map
-- north whatever side he stood on).
-- done: a mine already stands at the first vertex (the mid-air one, X.ConsiderAirMine): the first vertex faces it and
-- only the other two come back, 350+ from it.
-- Returns the spots and the info of MineRules.TriangleSpots (rejects, missing, first) for X.LogSpotReject; no line
-- here (it runs every think from X.PickProximityMine).
function X.MineTriangle(center, radius, done)
	local spots = {}
	if center == nil then
		return spots, { rejects = {}, missing = 0 }
	end
	local here = bot:GetLocation()
	local face = done or here
	local found, info = MineRules.TriangleSpots({
		cx = center.x,
		cy = center.y,
		angles = MineRules.TriangleAngles(center.x, center.y, face.x, face.y, done ~= nil),
		radius = radius,
		done = done,
		spotOk = X.MineSpotCheck(center, radius),
	})
	for i, spot in ipairs(found) do
		spots[i] = Vector(spot.x, spot.y, center.z)
	end
	return MineRules.SortNearest(spots, here.x, here.y), info
end
-- [SHy-TECHIES] mine-spot-reject: a triangle came back short of the spots it wanted (from=post-blast | air |
-- triangle), with the reasons of every spot tried (rej=) and of the first missing vertex's nominal spot (first=).
-- Every 3 s at most per from=: the air line and the post-blast line of one Blast Off come under a second apart.
function X.LogSpotReject(from, found, wanted, radius, airDone, info)
	if info == nil or (info.missing or 0) <= 0 then
		return
	end
	bot._spotRejectLogAt = bot._spotRejectLogAt or {}
	if DotaTime() < (bot._spotRejectLogAt[from] or -999) then
		return
	end
	bot._spotRejectLogAt[from] = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-spot-reject from=%s found=%d of=%d radius=%d air=%s first=%s rej=%s",
			DotaTime(),
			from,
			found,
			wanted,
			radius,
			airDone and "yes" or "no",
			info.first or "-",
			MineRules.RejectText(info.rejects)
		)
	)
end
-- The spot of a triangle to plant now (MineRules.PickTriangleSpot): the nearest one; with fewer
-- charges than spots (or one charge) only when it is within cast range + 150. Returns the spot or nil; the spot is
-- always spots[1] (MineRules.PickTriangleSpot returns index 1 or nil), so a caller may return spots[1]. Sets
-- bot._mineFrom = from (the mine-order line's from=) when it picks one.
function X.PickTriangleSpot(spots, from)
	local range = proximityMinesAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 450
	end
	local dists = {}
	for i, spot in ipairs(spots) do
		dists[i] = GetUnitToLocationDistance(bot, spot)
	end
	local index, why = MineRules.PickTriangleSpot({ dists = dists, charges = X.MineCharges(), range = range })
	if index == nil then
		X.LogMineSkip(from, why, dists[1] or 0)
		return nil
	end
	bot._mineFrom = from
	return spots[index]
end
-- [SHy-TECHIES] mine-skip: a mine spot too far for the charges left (every 5s at most).
function X.LogMineSkip(from, why, dist)
	if DotaTime() < (bot._mineSkipLogAt or -999) then
		return
	end
	bot._mineSkipLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-skip from=%s why=%s dist=%d charges=%d",
			DotaTime(),
			from or "?",
			why or "?",
			math.floor(dist or 0),
			X.MineCharges()
		)
	)
end
-- Minefield Sign on a finished 3-mine stack. Maintainer, 2026-11-26 (#161): "put the sign after 3-mines combo if the
-- enemies around is 2+". The stack is the mine triangle he builds around a Blast Off landing or a disabled enemy
-- (three mines 210 from the middle, 350 apart: mines cannot go closer, datafeed placement_radius 350). It counts as
-- finished when three of his mines stand within 400 of its middle, within 8s of its first mine.
-- Enemies: heroes seen in the last 3s within 1200 of the middle: the sign's minefield covers aura_radius 1000 around it
-- and is set off by an enemy hero within trigger_radius 200 (datafeed hero_id=105), so 1200 is who can walk into it.
-- The sign is planted where he stands (cast range 10) when every mine of the stack is inside its 1000 aura from there,
-- otherwise at the middle of the stack. Not below 25% HP (1.25s cast point next to 2+ enemy heroes).
function X.NoteMineStack(center, kind)
	if center == nil then
		return
	end
	local stack = bot._mineStack
	if
		stack ~= nil
		and not stack.done
		and DotaTime() - stack.at < 8
		and Fu.GetLocationToLocationDistance(stack.center, center) < 400
	then
		return
	end
	bot._mineStack = { center = center, kind = kind, at = DotaTime() }
end
function X.EnemiesSeenNear(location, radius, seconds)
	local count = 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if
				seen ~= nil
				and seen.time_since_seen <= seconds
				and Fu.GetLocationToLocationDistance(location, seen.location) <= radius
			then
				count = count + 1
			end
		end
	end
	return count
end
-- One line per stack (stacks are a few per fight), only with Scepter.
function X.LogStackSign(kind, why, stack, enemies, mines)
	if not bot:HasScepter() then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies %s why=%s stack=%s enemies=%d mines=%d hp=%.2f cd=%.0f scepter=true at=%.0f,%.0f",
			DotaTime(),
			kind,
			why,
			stack.kind or "?",
			enemies,
			mines,
			Fu.GetHP(bot),
			minefieldSignAbility:GetCooldownTimeRemaining(),
			stack.center.x,
			stack.center.y
		)
	)
end
function X.ConsiderStackSign()
	local pending = bot._stackSignOrder
	if pending ~= nil then
		if minefieldSignAbility:GetCooldownTimeRemaining() > 0 then
			X.LogStackSign("minefield-sign-placed", "stack", pending.stack, pending.enemies, pending.mines)
			bot._lastSign = { location = bot:GetLocation(), untilTime = DotaTime() + 240 }
			bot._signSpot = nil
			bot._stackSignOrder = nil
			return nil
		end
		if DotaTime() - pending.at > 3 then
			X.LogStackSign("minefield-sign-skip", "stack-not-cast", pending.stack, pending.enemies, pending.mines)
			bot._stackSignOrder = nil
			return nil
		end
		return pending.onSelf and bot:GetLocation() or pending.stack.center
	end
	local stack = bot._mineStack
	if stack == nil or stack.done then
		return nil
	end
	local mines = Fu.GetTechiesMinesInLoc(stack.center, 400)
	if #mines < 3 then
		if DotaTime() - stack.at > 8 then
			stack.done = true
			X.LogStackSign("minefield-sign-skip", "stack-unfinished", stack, 0, #mines)
		end
		return nil
	end
	stack.done = true
	local enemies = X.EnemiesSeenNear(stack.center, 1200, 3)
	local why = nil
	if not bot:HasScepter() then
		return nil
	elseif minefieldSignAbility:IsHidden() then
		why = "stack-hidden"
	elseif minefieldSignAbility:GetCooldownTimeRemaining() > 0 then
		why = "stack-cooldown"
	elseif not minefieldSignAbility:IsFullyCastable() then
		why = "stack-not-castable"
	elseif enemies < 2 then
		why = "stack-few-enemies"
	elseif Fu.GetHP(bot) < 0.25 then
		why = "stack-low-hp"
	end
	if why ~= nil then
		X.LogStackSign("minefield-sign-skip", why, stack, enemies, #mines)
		return nil
	end
	local auraRadius = minefieldSignAbility:GetSpecialValueInt("aura_radius")
	if auraRadius <= 0 then
		auraRadius = 1000
	end
	local onSelf = true
	for _, mine in ipairs(mines) do
		if GetUnitToUnitDistance(bot, mine) > auraRadius - 50 then
			onSelf = false
		end
	end
	bot._stackSignOrder = { at = DotaTime(), stack = stack, enemies = enemies, mines = #mines, onSelf = onSelf }
	return onSelf and bot:GetLocation() or stack.center
end
-- [SHy-TECHIES] minefield-sign-skip: why the standing Minefield Sign rule picked no spot. Only with Scepter, or when
-- the sign is not hidden without one (an API surprise). A new reason prints at once (15s apart at least), the same
-- reason again after 30s.
function X.LogSignSkip(why, extra)
	local scepter = bot:HasScepter()
	local hidden = minefieldSignAbility:IsHidden()
	if not scepter and hidden then
		return
	end
	local now = DotaTime()
	local lastAt = bot._signSkipLogAt or -999
	if now < lastAt + 15 or (why == bot._signSkipWhy and now < lastAt + 30) then
		return
	end
	bot._signSkipLogAt, bot._signSkipWhy = now, why
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies minefield-sign-skip why=%s hidden=%s level=%d scepter=%s cd=%.0f%s",
			now,
			why,
			tostring(hidden),
			minefieldSignAbility:GetLevel(),
			tostring(scepter),
			minefieldSignAbility:GetCooldownTimeRemaining(),
			extra or ""
		)
	)
end
-- [SHy-TECHIES]: mine combos and triangles, at most once per 5s per kind. muteKey: the text the 5 s mute compares
-- when the line carries values that change every think (the blast line's kill estimate); the kind itself otherwise.
function X.LogTechies(kind, mines, center, muteKey)
	muteKey = muteKey or kind
	bot._techiesLogAt = bot._techiesLogAt or {}
	if DotaTime() < (bot._techiesLogAt[muteKey] or -999) then
		return
	end
	bot._techiesLogAt[muteKey] = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f %s pid=%d mines=%d charges=%d at=%.0f,%.0f mp=%.2f",
			DotaTime(),
			kind,
			bot:GetPlayerID(),
			mines,
			X.MineCharges(),
			center and center.x or 0,
			center and center.y or 0,
			Fu.GetMP(bot)
		)
	)
end
-- A mine spot of the triangle around the last Blast Off landing, 1.75s to 3.5s after the order
-- (1s cast point and 0.75s flight, Valve data, then the stun). Spots already mined are skipped.
-- Every mine order, with the exact spot and its distance from Techies. The engine rejects some
-- with "Cast failed, but not sure why! (techies_land_mines, target loc ..., result: 24)"; matching
-- those coordinates against these lines shows whether the distance is the problem.
-- from= is the branch that picked the spot, walk= how far he walks before the cast (dist - range).
-- One order and one line per spot (MineRules.OrderStep): the same spot within 1 s is held while the
-- order runs and re-sent silently when another order replaced it.
function X.OrderMine(loc, kind, from)
	-- from= defaults to the branch ConsiderProximityMines picked (bot._mineFrom); a post-blast mine is its own branch.
	if from == nil and kind ~= "post-blast" then
		from = bot._mineFrom
	end
	bot._mineFrom = nil
	if loc == nil or not X.MineOrderOk() then
		return
	end
	local now = DotaTime()
	local prev = bot._mineOrder
	local mineLevel = math.max(1, math.min(#MineRules.RESTORE, proximityMinesAbility:GetLevel() or 1))
	local plan = MineRules.OrderPlan({
		has = prev ~= nil,
		planted = prev ~= nil and prev.planted,
		chargesThen = prev and prev.charges,
		charges = X.MineCharges(),
		age = prev and now - prev.at,
		-- Past the charge restore time a refill can hide the plant: no judgement (game 138 fix).
		refill = MineRules.RESTORE[mineLevel],
	})
	if plan == "expire" then
		bot._mineOrder = nil
		prev = nil
	end
	if plan == "keep" then
		-- One target spot per plan: the order is out. Walking or casting: leave it; replaced by another order: send
		-- it again, silently, to the same spot.
		if bot:IsCastingAbility() or bot:GetCurrentActionType() == BOT_ACTION_TYPE_USE_ABILITY then
			return
		end
		if now - (prev.sentAt or prev.at) >= MineRules.RESEND_GAP then
			prev.sentAt = now
			bot:Action_UseAbilityOnLocation(proximityMinesAbility, prev.loc)
		end
		return
	end
	if plan == "drop" then
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies mine-order-drop why=no-plant age=%.1f at=%.0f,%.0f charges=%d",
				now,
				now - prev.at,
				prev.loc.x,
				prev.loc.y,
				X.MineCharges()
			)
		)
		bot._mineOrder = nil
		prev = nil
	end
	local step = MineRules.OrderStep({
		sameSpot = prev ~= nil
			and (prev.loc.x - loc.x) ^ 2 + (prev.loc.y - loc.y) ^ 2 < MineRules.SAME_SPOT * MineRules.SAME_SPOT,
		age = prev ~= nil and now - prev.at or nil,
		underWay = bot:IsCastingAbility() or bot:GetCurrentActionType() == BOT_ACTION_TYPE_USE_ABILITY,
	})
	if step == "hold" then
		-- Walking to the spot or in the cast: a new order would restart it.
		return
	end
	if step == "resend" then
		bot:Action_UseAbilityOnLocation(proximityMinesAbility, loc)
		return
	end
	bot._mineOrder = { loc = loc, at = now, sentAt = now, charges = X.MineCharges() }
	bot._mineCastAt = now
	local dist = GetUnitToLocationDistance(bot, loc)
	local range = proximityMinesAbility:GetCastRange()
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f mine-order kind=%s from=%s at=%.2f,%.2f dist=%d range=%d walk=%d charges=%d",
			DotaTime(),
			kind,
			from or kind,
			loc.x,
			loc.y,
			math.floor(dist),
			range,
			math.max(0, math.floor(dist - range)),
			X.MineCharges()
		)
	)
	pcall(ChargeTracker.Issued, bot, proximityMinesAbility)
	bot:Action_UseAbilityOnLocation(proximityMinesAbility, loc)
end
-- The engage branch's spot: within the mine's cast range + 200 (MineRules.EngageSpotOk).
function X.EngageSpotOk(loc)
	local range = proximityMinesAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 450
	end
	local dist = GetUnitToLocationDistance(bot, loc)
	if MineRules.EngageSpotOk(dist, range) then
		return true
	end
	X.LogMineSkip("engage", "far", dist)
	return false
end
-- Any mine with one charge left: within cast range + 150, or no order (MineRules.LastChargeOk).
function X.MineReachOk(loc, from)
	if loc == nil then
		return false
	end
	local range = proximityMinesAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 450
	end
	local dist = GetUnitToLocationDistance(bot, loc)
	if MineRules.LastChargeOk(dist, X.MineCharges(), range) then
		return true
	end
	X.LogMineSkip(from, "last-charge-far", dist)
	return false
end
-- When Blast Off lands: its cast point plus the flight.
local function BlastLandAt()
	if bot._blastAt == nil then
		return nil
	end
	local flight = blastOffAbility:GetSpecialValueFloat("duration")
	if flight == nil or flight <= 0 then
		flight = 0.75
	end
	return bot._blastAt + blastOffAbility:GetCastPoint() + flight
end
-- The first think with Blast Off's cooldown running outside its cast phase after a (non-escape) Blast Off order: the
-- flight began. Kept per order (bot._blastFlightFor).
function X.TrackBlastFlight()
	if bot._blastAt == nil or bot._blastFlightFor == bot._blastAt or not blastOffAbility:IsTrained() then
		return
	end
	if blastOffAbility:GetCooldownTimeRemaining() > 0 and not blastOffAbility:IsInAbilityPhase() then
		bot._blastFlightFor = bot._blastAt
		bot._blastFlightAt = DotaTime()
	end
end
-- When he lands from the last Blast Off (BlastRules.LandedAt): from the flight seen, else the order's nominal landing
-- once the cast can no longer be coming; nil while it may still start (a walk-in to the cast range).
function X.BlastLandedAt()
	if bot._blastAt == nil then
		return nil
	end
	local flight = blastOffAbility:GetSpecialValueFloat("duration")
	if flight == nil or flight <= 0 then
		flight = 0.75
	end
	return BlastRules.LandedAt({
		now = DotaTime(),
		orderAt = bot._blastAt,
		flightAt = bot._blastFlightFor == bot._blastAt and bot._blastFlightAt or nil,
		cdRunning = blastOffAbility:GetCooldownTimeRemaining() > 0,
		castPoint = blastOffAbility:GetCastPoint(),
		flight = flight,
	})
end
-- Force Staff out after the landing combo (Veil, mines, Sticky Bomb come first in the order),
-- once per Blast Off, from 0.5s to 6s after landing, when an enemy hero is within 800 and he is
-- below 60% HP or two enemy heroes are on him. Force Staff pushes 600 the way he faces (Valve
-- data), so he turns toward the fountain first. The shared rule only pushes a hero already in
-- retreat mode and facing home, which he rarely is right after landing.
function X.ConsiderPostBlastEscape()
	local land = BlastLandAt()
	if land == nil or DotaTime() < land + 0.5 or DotaTime() > land + 6 or bot._forceBlastAt == bot._blastAt then
		return false
	end
	local slot = bot:FindItemSlot("item_force_staff")
	if slot < 0 or slot > 5 then
		slot = bot:FindItemSlot("item_hurricane_pike")
	end
	if slot < 0 or slot > 5 then
		return false
	end
	local force = bot:GetItemInSlot(slot)
	if force == nil or not force:IsFullyCastable() or bot:IsRooted() then
		return false
	end
	local foes = 0
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			foes = foes + 1
		end
	end
	if foes == 0 or (Fu.GetHP(bot) >= 0.6 and foes < 2) then
		return false
	end
	local home = GetTeam() == TEAM_RADIANT and Vector(-7172, -6652, 0) or Vector(6982, 6422, 0)
	local me = bot:GetLocation()
	local dx, dy = home.x - me.x, home.y - me.y
	local len = math.max(1, math.sqrt(dx * dx + dy * dy))
	local landing = Vector(me.x + dx / len * 600, me.y + dy / len * 600, me.z)
	if not IsLocationPassable(landing) then
		return false
	end
	if not bot:IsFacingLocation(home, 25) then
		bot:Action_MoveToLocation(Vector(me.x + dx / len * 200, me.y + dy / len * 200, me.z))
		return true
	end
	bot._forceBlastAt = bot._blastAt
	X.LogTechies(string.format("post-blast-force foes=%d hp=%.2f", foes, Fu.GetHP(bot)), 0, landing)
	bot:Action_UseAbilityOnEntity(force, bot)
	return true
end
-- Veil of Discord right after landing, once per Blast Off, with an enemy hero in its radius.
function X.ConsiderPostBlastVeil()
	local land = BlastLandAt()
	if land == nil or DotaTime() < land or DotaTime() > land + 2.5 or bot._veilBlastAt == bot._blastAt then
		return nil
	end
	local slot = bot:FindItemSlot("item_veil_of_discord")
	if slot < 0 or slot > 5 then
		return nil
	end
	local veil = bot:GetItemInSlot(slot)
	if veil == nil or not veil:IsFullyCastable() then
		return nil
	end
	local radius = veil:GetSpecialValueInt("debuff_radius")
	if radius == nil or radius <= 0 then
		radius = 600
	end
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			return veil
		end
	end
	return nil
end
-- Sticky Bomb after the post-blast mine decision (mines spent or not castable), once per Blast
-- Off, on the nearest enemy hero in range, from the landing (X.BlastLandedAt) for 3.25 s.
function X.ConsiderPostBlastSticky()
	if bot._blastAt == nil then
		return nil
	end
	local landedAt = X.BlastLandedAt()
	if landedAt == nil or DotaTime() < landedAt or DotaTime() - landedAt > 3.25 then
		return nil
	end
	-- The mines first (game 192 t=1359: Sticky went out while the mine decision waited for the mid-air mine's result,
	-- and the decision window closed during the Sticky cast): wait while the decision is still to come.
	if
		proximityMinesAbility:IsTrained()
		and not proximityMinesAbility:IsHidden()
		and bot._postBlastDecidedAt ~= bot._blastAt
		and DotaTime() - landedAt <= 1.75
	then
		return nil
	end
	if
		bot._stickyBlastAt == bot._blastAt
		or not stickyBombAbility:IsTrained()
		or not stickyBombAbility:IsFullyCastable()
	then
		return nil
	end
	local range = stickyBombAbility:GetCastRange() + 100
	local best, bestDist = nil, math.huge
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, range, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and not X.IsCursedByWyvern(enemy)
		then
			local dist = GetUnitToUnitDistance(bot, enemy)
			if dist < bestDist then
				best, bestDist = enemy, dist
			end
		end
	end
	if best == nil then
		return nil
	end
	return best:GetExtrapolatedLocation(0.5)
end
function X.ConsiderPostBlastSign()
	if bot._blastAt == nil or bot._signBlastAt == bot._blastAt then
		return false
	end
	local land = BlastLandAt()
	if land == nil or DotaTime() < land or DotaTime() > land + 2 then
		return false
	end
	if
		not bot:HasScepter()
		or minefieldSignAbility:IsHidden()
		or not minefieldSignAbility:IsFullyCastable()
		or not proximityMinesAbility:IsTrained()
	then
		return false
	end
	-- Maintainer, 2026-11-26 (#161): "the sign is too valuable for solo kill. make the sign optional in the combo. only
	-- plant if there are 2+ enemies". Counted like the stack rule: enemy heroes seen in the last 3s within 1200 of
	-- where he landed (1000 minefield area plus 200 trigger radius, datafeed hero_id=105). Fewer: no sign this Blast
	-- Off, straight to the mines; logged once per Blast Off.
	local enemies = X.EnemiesSeenNear(bot:GetLocation(), 1200, 3)
	if enemies < 2 then
		bot._signBlastAt = bot._blastAt
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies minefield-sign-skip why=post-blast-solo enemies=%d scepter=true",
				DotaTime(),
				enemies
			)
		)
		return false
	end
	return true, enemies
end
-- The mid-air mine (#376). Maintainer, 2026-12-13: "techies can plant mine when he is mid air blast off. so for the
-- triangle let's try to start plant one in the direction where blast off start to plant early even before landing.
-- then plant the rest 2". In the flight (game files techies_suicide: AbilityCastPoint 1.0, then duration 0.75) one
-- mine at the triangle's vertex on the side he flies in from (X.MineTriangle around the landing spot, nearest to where
-- he is in the air), once it is inside the mine's cast range (MineRules.AirStep), and only with an enemy hero the blast
-- can stun within its radius of the landing: after landing, the plan backs off with no stunned hero near.
-- The flight is read from the ability, not from a modifier: its first think with Blast Off's cooldown running and no
-- cast phase is the flight's start (an order in the cast point would cancel Blast Off). The flight has no modifier the
-- bot API shows (game 284 fix: the guessed modifier_techies_suicide_leap was never there, see MineRules.AirFlying), so
-- the order also waits until his position shows the flight (flight=yes|unknown flew= startDist=). Lines: mine-air
-- order=yes, then mine-air-result once (placed=yes when one of his mines stands near the vertex, mineDist= how far
-- from it; verdict=fail only when no mine was cast), or mine-air-drop
-- why=died|late when that result is read after his death or long after the landing (no verdict); mine-air order=no
-- why=<last reason> when the flight passed without one; two results placed=no (or one real flight cut) switch it
-- off for MineRules.AIR_OFF_SECONDS or until the next level (mine-air-off, then mine-air-on). Returns true when it
-- sent an order this think.
function X.ConsiderAirMine()
	if
		bot._blastAt == nil
		or bot._blastLoc == nil
		or not proximityMinesAbility:IsTrained()
		or proximityMinesAbility:IsHidden()
	then
		return false
	end
	local now = DotaTime()
	local air = bot._air
	if air == nil or air.blastAt ~= bot._blastAt then
		if now > (BlastLandAt() or now) + 1 then
			return false
		end
		air = { blastAt = bot._blastAt, thinks = 0 }
		bot._air = air
	end
	if air.ended then
		return false
	end
	if air.orderedAt ~= nil then
		X.AirMineResult(air, now)
		return false
	end
	local lastThinkAt = air.lastThinkAt
	air.lastThinkAt = now
	if air.castEnd == nil then
		if blastOffAbility:GetCooldownTimeRemaining() <= 0 or blastOffAbility:IsInAbilityPhase() then
			-- Cast point (or Blast Off was never cast): give up once the landing it would have had is well past.
			if now > (BlastLandAt() or now) + 1 then
				X.EndAirMine(air, "no-flight-seen")
			end
			return false
		end
		-- The cooldown is running: the cast point is over. Only a start seen from the think before it counts; thinks
		-- that did not run in the air (an invulnerable flight skips the item and spell think) end it here.
		if lastThinkAt == nil or now - lastThinkAt > 0.35 then
			X.EndAirMine(air, "no-think")
			return false
		end
		local flight = blastOffAbility:GetSpecialValueFloat("duration")
		if flight == nil or flight <= 0 then
			flight = 0.75
		end
		air.castEnd = now
		air.land = now + flight
		air.flight = flight
		air.startDist = GetUnitToLocationDistance(bot, bot._blastLoc)
		air.center = bot._blastLoc
		local airSpots, airInfo = X.MineTriangle(bot._blastLoc, 210)
		air.spot = airSpots[1] or false
		X.LogSpotReject("air", #airSpots, 3, 210, false, airInfo)
		if not bot._airModsLogged then
			-- Once per game: his modifiers in the air, so a game shows the flight modifier's real name.
			bot._airModsLogged = true
			local mods = {}
			for i = 0, math.min(bot:NumModifiers(), 24) - 1 do
				local name = bot:GetModifierName(i)
				if name ~= nil then
					mods[#mods + 1] = (string.gsub(name, "^modifier_", ""))
				end
			end
			pcall(
				print,
				string.format("[SHy-TECHIES] t=%.0f techies mine-air-mods mods=%s", now, table.concat(mods, ","))
			)
		end
	end
	air.thinks = air.thinks + 1
	local radius = blastOffAbility:GetSpecialValueInt("radius")
	if radius == nil or radius <= 0 then
		radius = 400
	end
	local enemyNear = false
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and not X.IsCursedByWyvern(enemy)
			and GetUnitToLocationDistance(enemy, bot._blastLoc) <= radius
		then
			enemyNear = true
			break
		end
	end
	local range = proximityMinesAbility:GetCastRange()
	if range == nil or range < 100 then
		range = 450
	end
	-- The real flight, from how far he came since its first think (MineRules.AirFlying; game 284 fix).
	local toLandNow = GetUnitToLocationDistance(bot, bot._blastLoc)
	air.flew = (air.startDist or toLandNow) - toLandNow
	air.flying = MineRules.AirFlying({
		startDist = air.startDist,
		dist = toLandNow,
		elapsed = now - air.castEnd,
		flight = air.flight,
	})
	local action, why = MineRules.AirStep({
		now = now,
		castEnd = air.castEnd,
		land = air.land,
		off = X.AirMineOff(now),
		ordered = false,
		disabled = bot:IsSilenced() or bot:IsStunned() or bot:IsHexed() or not bot:IsAlive(),
		spotOk = air.spot ~= false,
		enemyNear = enemyNear,
		dist = air.spot and GetUnitToLocationDistance(bot, air.spot) or 99999,
		range = range,
		cdLeft = proximityMinesAbility:GetCooldownTimeRemaining() or 0,
		charges = X.MineChargesNow(),
		sinceLast = now - (bot._mineCastAt or -999),
		flying = air.flying,
	})
	if action == "skip" then
		X.EndAirMine(air, why == "landed" and (air.why or "landed") or why)
		return false
	end
	air.why = why
	if action ~= "order" then
		return false
	end
	air.orderedAt = now
	air.chargesAt = X.MineCharges()
	-- His death count now: a result read after he died says nothing about the flight (X.AirMineResult).
	air.deathsAt = X.DeathCount()
	-- For the result line (X.AirMineResult): what may have ended the flight after this order.
	air.orderDist = toLandNow
	air.nearLand = toLandNow
	air.orderMode = bot:GetActiveMode()
	bot._mineCastAt = now
	pcall(ChargeTracker.Issued, bot, proximityMinesAbility)
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-air order=yes dist=%d spotDist=%d flight=%s flew=%d startDist=%d"
				.. " flightLeft=%.2f root=%s mode=%d charges=%d queued=%d at=%.0f,%.0f",
			now,
			math.floor(toLandNow),
			math.floor(GetUnitToLocationDistance(bot, air.spot)),
			air.flying or "?",
			math.floor(air.flew or 0),
			math.floor(air.startDist or -1),
			air.land - now,
			bot:IsRooted() and "yes" or "no",
			air.orderMode or -1,
			air.chargesAt,
			bot:NumQueuedActions(),
			air.spot.x,
			air.spot.y
		)
	)
	bot:Action_UseAbilityOnLocation(proximityMinesAbility, air.spot)
	-- That order replaced the queue behind Blast Off (the Delay to the landing and maybe the Tazer): queue them again,
	-- so no other spell goes out in the air and the Tazer still comes right after landing.
	bot:ActionQueue_Delay(math.max(0, air.land - now) + 0.1)
	if
		bot._blastTazerQueued
		and X.TazerUsable()
		and bot:GetMana() - proximityMinesAbility:GetManaCost() >= reactiveTazerAbility:GetManaCost()
	then
		if X.TazerIsUnitTarget() then
			bot:ActionQueue_UseAbilityOnEntity(reactiveTazerAbility, bot)
		else
			bot:ActionQueue_UseAbility(reactiveTazerAbility)
		end
	end
	return true
end
-- The mid-air mine's flight passed without an order: one line per Blast Off. castable= and tracked= tell why=charges
-- from a real empty count (X.MineChargesNow reads 0 whenever the mines are not castable with no cooldown running).
-- flew= / startDist= (game 284 fix): how far he came toward the landing since the flight's first think, and his
-- distance from it then (-1 before the flight was seen); why=no-flight is MineRules.AirFlying reading no flight.
function X.EndAirMine(air, why)
	air.ended = true
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-air order=no why=%s thinks=%d castable=%s tracked=%d"
				.. " flew=%d startDist=%d",
			DotaTime(),
			why or "?",
			air.thinks or 0,
			tostring(proximityMinesAbility:IsFullyCastable()),
			X.MineCharges(),
			math.floor(air.flew or 0),
			math.floor(air.startDist or -1)
		)
	)
end
-- His death count (GetHeroDeaths), or nil when the read fails: a count that moved since an order means he died in
-- between, also when a buyback had him back within a second.
function X.DeathCount()
	local ok, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	if ok and type(deaths) == "number" then
		return deaths
	end
	return nil
end
-- Where his mine nearest the mid-air spot stands (within MineRules.AIR_MINE_NEAR) and its distance from the spot, or
-- nil: the two other corners keep the 350 spacing from the mine itself.
function X.AirMineLocation(spot)
	local best, bestDist = nil, MineRules.AIR_MINE_NEAR
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		if unit ~= nil and not unit:IsNull() and Techies.IsMines(unit) then
			local dist = GetUnitToLocationDistance(unit, spot)
			if dist <= bestDist then
				best, bestDist = unit:GetLocation(), dist
			end
		end
	end
	return best, best ~= nil and bestDist or nil
end
-- The mid-air mine's result, once: on the first think at or after the landing and at least
-- MineRules.AIR_RESULT_AFTER after the order (the landing plan waits for it; it cannot start before the Delay queued to
-- landing + 0.1 anyway). placed=yes when one of his mines stands at the vertex. toLand= is his distance from the
-- landing spot then: past MineRules.AIR_FLIGHT_CUT_FAR with the mine cast, and never within MineRules.AIR_FLIGHT_CUT of
-- it since the order (near=), the order cut the flight short, which switches the air mine off at once (mine-air-off
-- why=flight-cut, MineRules.AirVerdict); once that near, he landed and was moved after (verdict=moved, game 321
-- t=1917). cd= / charges= are printed
-- apart (the charge count can also move on the Tazer's mana drop after landing).
function X.AirMineResult(air, now)
	local cdLeft = proximityMinesAbility:GetCooldownTimeRemaining() or 0
	if cdLeft > 0 then
		air.cdSeen = true
	end
	local mineLocation, mineDist = X.AirMineLocation(air.spot)
	local mineNear = mineLocation ~= nil
	local age = now - air.orderedAt
	-- On every think from the order to the result (game 284 fix): the closest he came to the landing, which tells a
	-- flight cut from a landing he was moved off after (MineRules.AirVerdict, game 321 fix), and, log only, whether a
	-- stun, hex or silence held him.
	local toLand = GetUnitToLocationDistance(bot, bot._blastLoc)
	air.nearLand = math.min(air.nearLand or toLand, toLand)
	if bot:IsStunned() or bot:IsHexed() or bot:IsSilenced() then
		air.disSeen = true
	end
	if age < MineRules.AIR_RESULT_AFTER or now < air.land then
		return
	end
	-- Cast (its cooldown ran after the order) but not found: the landing plan leaves that corner to it all the same.
	air.placed = mineNear or air.cdSeen == true
	air.ended = true
	local chargesNow = X.MineCharges()
	-- Game 245 fix (MineRules.AirResultDrop): a result read after he died (this think does not run while he is dead, so
	-- it comes at the respawn, at the fountain) or long after the landing gives no verdict, no fail count and no
	-- switch-off. One mine-air-drop line says why; mine= is whether a mine of his stands at the vertex.
	local deaths = X.DeathCount()
	local dropWhy = MineRules.AirResultDrop({
		alive = bot:IsAlive(),
		deaths = deaths,
		deathsAt = air.deathsAt,
		sinceLand = now - air.land,
	})
	if dropWhy ~= nil then
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies mine-air-drop why=%s age=%.2f late=%.2f toLand=%d mine=%s charges=%d"
					.. " chargesAt=%d cd=%s deaths=%d deathsAt=%d fails=%d",
				now,
				dropWhy,
				age,
				now - air.land,
				math.floor(toLand),
				mineNear and "yes" or "no",
				chargesNow,
				air.chargesAt or 0,
				air.cdSeen and "seen" or "no",
				deaths or -1,
				air.deathsAt or -1,
				bot._airFails or 0
			)
		)
		return
	end
	-- MineRules.AirVerdict: a flight cut only with the mine really cast (standing, cooldown seen or a charge spent) and
	-- toLand past AIR_FLIGHT_CUT_FAR with near= past AIR_FLIGHT_CUT (game 321 fix: near=36 then moved 352 off it read as
	-- a cut); a mine never cast is a fail (game 212 t=2052: charges=4 chargesAt=4 cd=no toLand=163 switched it off for
	-- the game as a flight cut).
	local verdict, fails, offWhy = MineRules.AirVerdict({
		placed = mineNear,
		cdSeen = air.cdSeen == true,
		chargeUsed = chargesNow < (air.chargesAt or 0),
		toLand = toLand,
		nearLand = air.nearLand,
		fails = bot._airFails or 0,
	})
	bot._airFails = fails
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-air-result placed=%s charges=%d chargesAt=%d cd=%s"
				.. " landed=%s toLand=%d queued=%d age=%.2f verdict=%s fails=%d mineDist=%d orderDist=%d near=%d"
				.. " dis=%s mode=%d/%d",
			now,
			mineNear and "yes" or "no",
			chargesNow,
			air.chargesAt or 0,
			air.cdSeen and "seen" or "no",
			now >= air.land and "yes" or "no",
			math.floor(toLand),
			bot:NumQueuedActions(),
			age,
			verdict,
			fails,
			math.floor(mineDist or -1),
			math.floor(air.orderDist or -1),
			math.floor(air.nearLand or -1),
			air.disSeen and "yes" or "no",
			air.orderMode or -1,
			bot:GetActiveMode() or -1
		)
	)
	if offWhy ~= nil and not bot._airOff then
		bot._airOff = true
		bot._airOffAt = now
		bot._airOffLevel = proximityMinesAbility:GetLevel()
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies mine-air-off why=%s fails=%d toLand=%d for=%d level=%d",
				now,
				offWhy,
				fails,
				math.floor(toLand),
				MineRules.AIR_OFF_SECONDS,
				bot._airOffLevel or 0
			)
		)
	end
end
-- Whether the mid-air mine is switched off now (MineRules.AirOffActive): it comes back MineRules.AIR_OFF_SECONDS
-- after it went off, or on the next level of Proximity Mines, with the fail count reset (it used to stay off for the
-- rest of the game: game 212, 20 Blast Offs with why=off from 34:12 to 76:00). One mine-air-on line when it does.
function X.AirMineOff(now)
	if not bot._airOff then
		return false
	end
	local level = proximityMinesAbility:GetLevel()
	local off, why = MineRules.AirOffActive({
		off = true,
		offAt = bot._airOffAt,
		offLevel = bot._airOffLevel,
		now = now,
		level = level,
	})
	if off then
		return true
	end
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-air-on why=%s offFor=%d level=%d fails=%d",
			now,
			why or "?",
			math.floor(now - (bot._airOffAt or now)),
			level or 0,
			bot._airFails or 0
		)
	)
	bot._airOff = false
	bot._airOffAt = nil
	bot._airOffLevel = nil
	bot._airFails = 0
	return false
end
-- Decides once per Blast Off, after landing (1.75s to 3.5s after the order: 1s cast point and 0.75s flight,
-- Valve data): a mine plan around him (X.StartMinePlan) or the back-off (X.RunPostBlastBackoff), never both. It
-- used to run on every think and could plant after it had decided to back off (game 131 t=1137, 1270, 1413:
-- mine-skip why=no-stunned-hero and post-blast-backoff, then three post-blast mine-order lines within a second).
function X.ConsiderPostBlastMines()
	if bot._blastAt == nil or bot._blastLoc == nil then
		return
	end
	-- From the landing (X.BlastLandedAt), for 1.75 s: the old window of 1.75 to 3.5 s after the order closed before a
	-- late cast landed (game 192 t=1356: a walk-in, the flight began 2.8 s after the order).
	local landedAt = X.BlastLandedAt()
	if landedAt == nil or DotaTime() - landedAt > 1.75 then
		return
	end
	if
		DotaTime() < landedAt
		or bot._postBlastDecidedAt == bot._blastAt
		or not proximityMinesAbility:IsTrained()
		or proximityMinesAbility:IsHidden()
	then
		return
	end
	-- The mid-air mine's result first (X.AirMineResult, at most MineRules.AIR_RESULT_AFTER after its order).
	local air = bot._air
	if air ~= nil and (air.blastAt ~= bot._blastAt or air.orderedAt == nil) then
		air = nil
	end
	if air ~= nil and air.placed == nil then
		return
	end
	bot._postBlastDecidedAt = bot._blastAt
	-- Around Techies himself, so no walking, but only while an enemy hero within 500 of him is stunned or disabled
	-- right now (maintainer 2026-12-12: "keep put mine triangle around himself if the enemy is successfully stunned.
	-- that will make him cast fast without having to move to plant. if there is no enemy in mine blast, back off
	-- using tazer"). Game: t=1350 blast at 6330,-2612, then three post-blast mines 209-210 around him where only
	-- creeps stood (heroes ~500 away), and he retreated outnumbered at 1355. Mine radius 500, delay 1 (Valve data).
	-- Otherwise: no mines, once per blast a mine-skip line, and X.RunPostBlastBackoff (Tazer on himself, 2s toward
	-- the fountain).
	local heroesNear, stunnedNear = 0, 0
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 500, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() and not X.IsCursedByWyvern(enemy) then
			heroesNear = heroesNear + 1
			if Fu.IsDisabled(enemy) or enemy:IsStunned() then
				stunnedNear = stunnedNear + 1
			end
		end
	end
	if BlastRules.PostBlastPlant({ stunnedNear = stunnedNear }) then
		-- With the mid-air mine down, the other two vertices only, around the same center as that mine (the landing spot
		-- it was aimed at): a center a few units off would put them under the 350 spacing from it. Otherwise all three
		-- around him, as before.
		local done = air ~= nil and air.placed and air.spot or nil
		-- Measure from the mine itself when it stands a few units off its spot (the 350 spacing counts from it).
		if done then
			done = X.AirMineLocation(done) or done
		end
		local center = bot:GetLocation()
		if done and air.center ~= nil and GetUnitToLocationDistance(bot, air.center) <= 150 then
			center = air.center
		end
		local radius = done and MineRules.AIR_REST_RADIUS or 210
		local spots, spotInfo = X.MineTriangle(center, radius, done)
		X.LogSpotReject("post-blast", #spots, done and 2 or 3, radius, done ~= nil, spotInfo)
		X.StartMinePlan(spots, "post-blast", center)
		if done and bot._minePlan ~= nil then
			-- The 0.25 s between mines counts from the mid-air one.
			bot._minePlan.castAt = air.orderedAt
		end
		return
	end
	X.EndMinePlan(nil)
	bot._backoffBlastAt = bot._blastAt
	bot._postBlastBackoffUntil = DotaTime() + 2
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-skip from=post-blast why=no-stunned-hero heroesNear=%d",
			DotaTime(),
			heroesNear
		)
	)
	pcall(print, string.format("[SHy-TECHIES] t=%.0f techies mine-plan-end planted=0 of=0 why=backoff", DotaTime()))
end
-- Charges he can spend now: the tracker's count, but 0 when the ability is not castable with no cooldown running and
-- the mana there (a charge ability reads cd=0.0 with no charge left: old [SHy-CHARGES] probes, castable=false cd=0.0
-- tracked=0). Not within 0.35 s of his last mine order: whether the mines' 0.25 s reads as a cooldown is unverified
-- (Lich's and Shadow Demon's charge spells read cd=0.2-0.3), and "not castable, cd 0" then is that 0.25 s.
function X.MineChargesNow()
	local charges = X.MineCharges()
	if
		DotaTime() - (bot._mineCastAt or -999) >= 0.35
		and not proximityMinesAbility:IsFullyCastable()
		and proximityMinesAbility:GetCooldownTimeRemaining() <= 0
		and bot:GetMana() >= proximityMinesAbility:GetManaCost()
	then
		return 0
	end
	return charges
end
-- A plan of mine spots (post-blast triangle around him): one mine per think (X.StepMinePlan). As many spots as charges
-- and mana allow; it ends after MineRules.PLAN_SECONDS. Logs mine-plan-end at once when no mine fits.
function X.StartMinePlan(spots, kind, center)
	X.EndMinePlan(nil)
	local cost = proximityMinesAbility:GetManaCost()
	local byMana = cost > 0 and math.floor(bot:GetMana() / cost) or #spots
	local charges = X.MineChargesNow()
	local n = math.max(0, math.min(#spots, charges, byMana))
	if n == 0 then
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies mine-plan-end planted=0 of=0 why=%s spots=%d charges=%d",
				DotaTime(),
				#spots == 0 and "spots" or (charges <= 0 and "charges" or "mana"),
				#spots,
				charges
			)
		)
		return
	end
	-- found / startCharges / byMana: which bound set n, printed on the mine-plan-end line (game 212: planted=1 of=1
	-- with 3 charges, and the line could not say whether the spots or the mana cut it).
	local plan = {
		spots = {},
		n = n,
		i = 1,
		planted = 0,
		kind = kind,
		center = center,
		found = #spots,
		startCharges = charges,
		byMana = byMana,
	}
	for i = 1, n do
		plan.spots[i] = spots[i]
	end
	plan.untilTime = DotaTime() + MineRules.PLAN_SECONDS
	bot._minePlan = plan
end
-- Ends the running plan (if any) with one mine-plan-end line; why=nil ends it silently (a new plan replaces it).
function X.EndMinePlan(why)
	local plan = bot._minePlan
	bot._minePlan = nil
	if plan == nil or why == nil then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-plan-end planted=%d of=%d why=%s kind=%s charges=%d spots=%d"
				.. " startCharges=%d byMana=%d",
			DotaTime(),
			plan.planted,
			plan.n,
			why,
			plan.kind or "?",
			X.MineCharges(),
			plan.found or 0,
			plan.startCharges or 0,
			math.min(plan.byMana or 0, 99)
		)
	)
end
-- One step of the mine plan per think (MineRules.PlanStep). A step's cast counts as seen when the cooldown runs, the
-- charge count dropped or the mana dropped by about a mine's cost since its order; then the next spot, once the 0.25 s
-- cooldown is over. ChargeTracker.Issued once per spot ordered. Returns true while it holds the think.
function X.StepMinePlan()
	local plan = bot._minePlan
	if plan == nil then
		return false
	end
	local now = DotaTime()
	local cdLeft = proximityMinesAbility:GetCooldownTimeRemaining() or 0
	if plan.orderedAt ~= nil then
		local cost = proximityMinesAbility:GetManaCost()
		if
			cdLeft > 0
			or X.MineCharges() < plan.chargesAt
			or (cost > 0 and plan.manaAt - bot:GetMana() >= cost * 0.75)
		then
			plan.planted = plan.planted + 1
			plan.i = plan.i + 1
			plan.castAt = plan.orderedAt
			plan.orderedAt = nil
		end
	end
	local action, why = MineRules.PlanStep({
		i = plan.i,
		n = plan.n,
		now = now,
		untilTime = plan.untilTime,
		ordered = plan.orderedAt ~= nil,
		orderAge = plan.orderedAt ~= nil and now - plan.orderedAt or nil,
		tries = plan.tries,
		sinceCast = plan.castAt ~= nil and now - plan.castAt or nil,
		cdLeft = cdLeft,
		charges = X.MineChargesNow(),
	})
	if action == "end" then
		X.EndMinePlan(why)
		return false
	end
	if action == "wait" then
		return true
	end
	local spot = plan.spots[plan.i]
	if action == "skip" then
		plan.orderedAt = nil
		plan.i = plan.i + 1
		return true
	end
	if action == "resend" then
		plan.tries = plan.tries + 1
		plan.orderedAt = now
		bot._mineCastAt = now
		bot:Action_UseAbilityOnLocation(proximityMinesAbility, spot)
		return true
	end
	-- plant
	if not plan.noted and plan.center ~= nil then
		plan.noted = true
		X.NoteMineStack(plan.center, plan.kind)
	end
	plan.orderedAt = now
	bot._mineCastAt = now
	plan.tries = 1
	plan.chargesAt = X.MineCharges()
	plan.manaAt = bot:GetMana()
	pcall(
		print,
		string.format(
			"[SHy-TECHIES] t=%.0f techies mine-plant step=%d/%d at=%.0f,%.0f cd=%.2f charges=%d since=%.2f kind=%s",
			now,
			plan.i,
			plan.n,
			spot.x,
			spot.y,
			cdLeft,
			plan.chargesAt,
			now - (plan.lastPlantAt or now),
			plan.kind or "?"
		)
	)
	plan.lastPlantAt = now
	pcall(ChargeTracker.Issued, bot, proximityMinesAbility)
	bot:Action_UseAbilityOnLocation(proximityMinesAbility, spot)
	return true
end
-- Backoff after a blast that stunned nobody near him: Reactive Tazer on himself (speed), then 2s toward our fountain
-- instead of planting or attacking. Returns true while it holds the think.
function X.RunPostBlastBackoff()
	local now = DotaTime()
	if now >= (bot._postBlastBackoffUntil or 0) then
		return false
	end
	if bot._backoffTazerBlastAt ~= bot._backoffBlastAt then
		bot._backoffTazerBlastAt = bot._backoffBlastAt
		local tazer = X.TazerUsable() and reactiveTazerAbility:GetManaCost() <= bot:GetMana()
		pcall(
			print,
			string.format("[SHy-TECHIES] t=%.0f techies post-blast-backoff tazer=%s", now, tazer and "yes" or "no")
		)
		if tazer then
			X.NoteTazerOrder(bot, "post-blast-backoff")
			if X.TazerIsUnitTarget() then
				bot:Action_UseAbilityOnEntity(reactiveTazerAbility, bot)
			else
				bot:Action_UseAbility(reactiveTazerAbility)
			end
			bot._tazerCastAt = now
			bot._backoffHoldUntil = now + 0.35
			return true
		end
	end
	if now < (bot._backoffHoldUntil or 0) then
		return true
	end
	bot:Action_MoveToLocation(Fu.Site.GetXUnitsTowardsLocation(bot, Fu.GetTeamFountain(), 600))
	return true
end
-- The tower, Roshan and Tormentor mines leave mana for one Blast Off and one Reactive Tazer (MineRules.ObjectiveManaOk,
-- game 138 fix). A skip prints [SHy-TECHIES] techies mine-skip from= why=reserve (every 5 s at most).
function X.ObjectiveMineManaOk(from)
	local ok, spare, reserve = MineRules.ObjectiveManaOk({
		mana = bot:GetMana(),
		mineCost = proximityMinesAbility:GetManaCost(),
		blastCost = blastOffAbility:IsTrained() and blastOffAbility:GetManaCost() or 0,
		tazerCost = reactiveTazerAbility:IsTrained() and reactiveTazerAbility:GetManaCost() or 0,
	})
	if not ok and DotaTime() >= (bot._mineReserveLogAt or -99) + 5 then
		bot._mineReserveLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-TECHIES] t=%.0f techies mine-skip from=%s why=reserve mp=%d cost=%d reserve=%d spare=%d",
				DotaTime(),
				from,
				math.floor(bot:GetMana()),
				proximityMinesAbility:GetManaCost(),
				reserve,
				math.floor(spare)
			)
		)
	end
	return ok
end
-- The spot ConsiderProximityMines checks; sets bot._mineFrom to the branch that picked it.
function X.PickProximityMine()
	if not proximityMinesAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, proximityMinesAbility:GetCastRange())
	local searchRadius = 400
	local manaCost = proximityMinesAbility:GetManaCost()
	-- A disabled enemy in reach: build the triangle around it, one mine per think (cast point 0).
	if
		Fu.IsValidHero(botTarget)
		and Fu.IsDisabled(botTarget)
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and not Fu.IsSuspiciousIllusion(botTarget)
		and GetUnitToUnitDistance(bot, botTarget) <= castRange + 210
		and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
	then
		local spots, spotInfo = X.MineTriangle(botTarget:GetLocation(), 210)
		X.LogSpotReject("triangle", #spots, 3, 210, false, spotInfo)
		local spot = X.PickTriangleSpot(spots, "triangle")
		if spot ~= nil and GetUnitToLocationDistance(bot, spot) <= castRange + 100 then
			X.LogTechies("triangle", #spots, botTarget:GetLocation())
			bot._mineStackCenter = botTarget:GetLocation()
			return BOT_ACTION_DESIRE_HIGH, spots[1]
		end
	end
	if isEngaging then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange + searchRadius)
			and not Fu.IsChasingTarget(bot, botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			local enemiesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if
				Fu.CanKillTarget(botTarget, twoMinesDamage, DAMAGE_TYPE_MAGICAL)
				or alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget
			then
				enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), Techies.nMinMineDistance)
				if enemiesNearTarget ~= nil and #enemiesNearTarget >= 1 then
					local placeScore, placeLocation =
						Techies.GetGoodPlaceForMiningNear(Fu.GetCenterOfUnits(enemiesNearTarget))
					if placeScore > 0 and X.EngageSpotOk(placeLocation) then
						bot._mineFrom = "engage"
						return BOT_ACTION_DESIRE_HIGH, placeLocation
					end
				else
					local placeScore, placeLocation = Techies.GetGoodPlaceForMiningNear(botTarget:GetLocation())
					if placeScore > 0 and X.EngageSpotOk(placeLocation) then
						bot._mineFrom = "engage"
						return BOT_ACTION_DESIRE_HIGH, placeLocation
					end
				end
			end
		end
	end
	local enemiesInRange = Fu.GetNearbyHeroes(bot, castRange + searchRadius, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(enemiesInRange) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.GetManaAfter(manaCost) > 0.5
			and not isRetreating
			and hpRatio > Fu.GetHP(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			local alliesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
			local enemiesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
			if alliesNearEnemy ~= nil and enemiesNearEnemy ~= nil and #alliesNearEnemy >= #enemiesNearEnemy then
				-- The mine's own cast range (450), not castRange (the attack-range rule: 800): a spot at 800 made
				-- him walk 350 while the spot moved with the enemy (game 134 t=2606-2614).
				local mineRange = proximityMinesAbility:GetCastRange()
				if mineRange == nil or mineRange < 100 then
					mineRange = 450
				end
				local here = bot:GetLocation()
				local enemySpot = enemyHero:GetExtrapolatedLocation(0.5)
				if GetUnitToLocationDistance(bot, enemySpot) < castRange + 100 then
					local spotX, spotY = MineRules.InsideSpot(here.x, here.y, enemySpot.x, enemySpot.y, mineRange)
					bot._mineFrom = "fight"
					return BOT_ACTION_DESIRE_HIGH, Vector(spotX, spotY, enemySpot.z or 0)
				end
			end
		end
	end
	if isRetreating then
		local enemiesInRange = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(enemiesInRange) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
			then
				local alliesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				if
					alliesNearEnemy ~= nil
					and enemiesNearEnemy ~= nil
					and (#enemiesNearEnemy > #alliesNearEnemy or bot:WasRecentlyDamagedByAnyHero(1))
					and Fu.CanKillTarget(enemyHero, mineDamage, DAMAGE_TYPE_MAGICAL)
				then
					local mineSpot = (bot:GetLocation() + enemyHero:GetLocation()) / 2
					bot._mineFrom = "retreat"
					if GetUnitToLocationDistance(bot, mineSpot) <= castRange then
						return BOT_ACTION_DESIRE_HIGH, mineSpot
					else
						return BOT_ACTION_DESIRE_HIGH, bot:GetLocation()
					end
				end
			end
		end
	end
	if Fu.IsPushing(bot) then
		local enemyTowers = bot:GetNearbyTowers(1200, true)
		if
			enemyTowers ~= nil
			and #enemyTowers >= 1
			and Fu.IsValidBuilding(enemyTowers[1])
			and Fu.CanBeAttacked(enemyTowers[1])
		then
			local alliesNearTower = Fu.GetAlliesNearLoc(enemyTowers[1]:GetLocation(), bot:GetAttackRange())
			local enemiesNearTower = Fu.GetEnemiesNearLoc(enemyTowers[1]:GetLocation(), 1600)
			if
				alliesNearTower ~= nil
				and #alliesNearTower >= 1
				and enemiesNearTower ~= nil
				and #enemiesNearTower == 0
			then
				-- Mines deal 30% to buildings. Ring the tower with the 350-spaced triangle
				-- instead of one random spot that blocks the next mine.
				local spots = X.MineTriangle(enemyTowers[1]:GetLocation(), 250)
				local spot = X.ObjectiveMineManaOk("tower") and X.PickTriangleSpot(spots, "tower") or nil
				if spot ~= nil then
					X.LogTechies("tower", #spots, enemyTowers[1]:GetLocation())
					bot._mineFrom = "tower"
					return BOT_ACTION_DESIRE_HIGH, spot
				end
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, searchRadius)
			and isAttacking
			and not Techies.IsOtherMinesClose(botTarget:GetLocation())
			and X.ObjectiveMineManaOk("roshan")
		then
			bot._mineFrom = "roshan"
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and isAttacking
			and not Techies.IsOtherMinesClose(botTarget:GetLocation())
			and X.ObjectiveMineManaOk("tormentor")
		then
			bot._mineFrom = "tormentor"
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if Fu.IsFarming(bot) and Fu.GetManaAfter(manaCost) > 0.3 then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(searchRadius)
		if neutralCreeps ~= nil then
			if #neutralCreeps > 1 then
				bot._mineFrom = "farm"
				return BOT_ACTION_DESIRE_HIGH, neutralCreeps[1]:GetLocation()
			end
		end
		local laneCreeps = bot:GetNearbyLaneCreeps(searchRadius, true)
		if laneCreeps ~= nil then
			if #laneCreeps > 1 then
				bot._mineFrom = "lane"
				return BOT_ACTION_DESIRE_HIGH, laneCreeps[1]:GetLocation()
			end
		end
	end
	-- No idle mining at random map spots: it spent mana on mines nobody walked into.
	return BOT_ACTION_DESIRE_NONE, 0
end
-- A Proximity Mine spot (X.PickProximityMine), only when MineReachOk passes (with one charge left: within cast
-- range + 150). bot._mineFrom names the branch for X.OrderMine's from= and is cleared when there is no mine.
-- No spot within placement_radius 350 of one of his mines (game files): most likely the game refuses it (unverified:
-- the same block also has min_distance 150). Game 131 t=1917-1918:
-- the farm branch aimed at a walking neutral creep, the first mine went down (charges 3 -> 2), then four more orders at
-- spots 52, 122, 176 and 223 from it, every ~0.25 s, with the charges unchanged.
function X.ConsiderProximityMines()
	bot._mineFrom = nil
	if not X.MineOrderOk() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local desire, loc = X.PickProximityMine()
	if desire > 0 and X.MineReachOk(loc, bot._mineFrom) then
		if Techies.IsOtherMinesClose(loc) then
			X.LogMineSkip(bot._mineFrom, "placement", GetUnitToLocationDistance(bot, loc))
		else
			return desire, loc
		end
	end
	bot._mineFrom = nil
	return BOT_ACTION_DESIRE_NONE, 0
end
-- The gate for every mine order (MineRules.CanOrder): not while the 0.25 s between two mines runs, not with no charge.
function X.MineOrderOk()
	return (MineRules.CanOrder(proximityMinesAbility:GetCooldownTimeRemaining() or 0, X.MineChargesNow()))
end
function X.IsSuitableToPlaceMine()
	local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 2000)
	local activeMode = bot:GetActiveMode()
	local teamFightLocation = Fu.GetTeamFightLocation(bot)
	if
		activeMode == BOT_MODE_RETREAT and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_HIGH
		or activeMode == BOT_MODE_RUNE and DotaTime() > 0
		or activeMode == BOT_MODE_DEFEND_ALLY
		or isEngaging and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_MODERATE
		or Fu.IsPushing(bot) and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_MODERATE
		or Fu.IsDefending(bot)
		or Fu.IsDoingRoshan(bot)
		or Fu.IsDoingTormentor(bot)
		or bot:GetLevel() <= 6
		or teamFightLocation ~= nil
		or nearbyEnemies ~= nil and #nearbyEnemies >= 1
	then
		return false
	end
	return true
end
function X.IsIBecameTheTarget(units)
	for _, unit in pairs(units) do
		if unit ~= nil and unit:CanBeSeen() and unit:GetAttackTarget() == bot then
			return true
		end
	end
	return false
end
function X.IsEnemyCloserToWardLocation(location, distance)
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		local lastSeenInfo = GetHeroLastSeenInfo(playerId)
		if lastSeenInfo ~= nil then
			local lastSeen = lastSeenInfo[1]
			if
				lastSeen ~= nil
				and lastSeen.time_since_seen < 5
				and Fu.GetDistance(lastSeen.location, location) < distance
			then
				return true
			end
		end
	end
	return false
end
-- Tazer can report castable while hidden (seen with two Techies on one team). Every order on it
-- is then refused, so nothing that needs it may count on it.
function X.TazerUsable()
	if not reactiveTazerAbility:IsFullyCastable() then
		return false
	end
	if reactiveTazerAbility:IsHidden() then
		if DotaTime() >= (bot._tazerHiddenLogAt or -999) then
			bot._tazerHiddenLogAt = DotaTime() + 30
			pcall(
				print,
				string.format(
					"[SHy-TECHIES] t=%.0f tazer-hidden pid=%d lvl=%d stopHidden=%s buff=%s",
					DotaTime(),
					bot:GetPlayerID(),
					reactiveTazerAbility:GetLevel(),
					tostring(tazerStopAbility == nil or tazerStopAbility:IsNull() or tazerStopAbility:IsHidden()),
					tostring(bot:HasModifier("modifier_techies_reactive_tazer"))
				)
			)
		end
		return false
	end
	return true
end
-- Blast Off and the Tazer are both up with mana for both, and the target is about to be in
-- Blast Off range. Only then is the Tazer kept back to follow the Blast Off; it never holds
-- the Blast Off itself, and it is not kept when there is no target close.
function X.ComboReady()
	if
		not (
			blastOffAbility:IsFullyCastable()
			and not blastOffAbility:IsHidden()
			and reactiveTazerAbility:IsFullyCastable()
			and not reactiveTazerAbility:IsHidden()
			and bot:GetMana() >= reactiveTazerAbility:GetManaCost() + blastOffAbility:GetManaCost()
		)
	then
		return false
	end
	local range = Fu.GetProperCastRange(false, bot, blastOffAbility:GetCastRange()) + 300
	-- No combo without a kill: the Tazer is not held back for one that will not happen.
	return Fu.IsValidTarget(botTarget) and GetUnitToUnitDistance(bot, botTarget) <= range and X.ComboKills(botTarget)
end
return X
