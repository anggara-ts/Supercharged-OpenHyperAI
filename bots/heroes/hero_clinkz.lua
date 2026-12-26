-- Clinkz: skill build, item build, and ability use for this hero.
-- Accidental globals made file-local (#13): every bot shares one Lua state, so these were shared.
local GetMostHPCreepLevel
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = {
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } },
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } },
}
-- tAllAbilityBuildList[2]: Skeleton Walk (ultimate) moved to entry 11 (level 12); it sat at entry 12 (level 13), a level late.
local tAllAbilityBuildList =
	{ { 2, 3, 2, 3, 3, 6, 2, 2, 1, 1, 6, 1, 1, 3, 6 }, { 2, 3, 2, 3, 3, 6, 2, 2, 1, 1, 6, 1, 1, 3, 6 } }
local nAbilityBuildList
local nTalentBuildList
if sRole == "pos_1" then
	nAbilityBuildList = tAllAbilityBuildList[1]
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
else
	nAbilityBuildList = tAllAbilityBuildList[2]
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 38,574 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_falcon_blade",
	"item_power_treads",
	"item_desolator",
	"item_aghanims_shard",
	"item_dragon_lance",
	"item_greater_crit",
	"item_black_king_bar",
	"item_ultimate_scepter",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_hydras_breath",
	"item_moon_shard",
	"item_satanic",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 29,545 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_falcon_blade",
	"item_power_treads",
	"item_oblivion_staff",
	"item_desolator",
	"item_orchid",
	"item_aghanims_shard",
	"item_lesser_crit",
	"item_bloodthorn",
	"item_greater_crit",
	"item_ultimate_scepter",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_hurricane_pike",
	"item_nullifier",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 2,870 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_falcon_blade",
	"item_power_treads",
	"item_oblivion_staff",
	"item_desolator",
	"item_orchid",
	"item_aghanims_shard",
	"item_lesser_crit",
	"item_bloodthorn",
	"item_greater_crit",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_hurricane_pike",
	"item_sphere",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 3,362 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_falcon_blade",
	"item_power_treads",
	"item_orchid",
	"item_desolator",
	"item_aghanims_shard",
	"item_bloodthorn",
	"item_sheepstick",
	"item_travel_boots",
	"item_ultimate_scepter",
	"item_moon_shard",
	"item_ultimate_scepter_2",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 1,464 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_faerie_fire",
	"item_magic_stick",
	"item_magic_wand",
	"item_falcon_blade",
	"item_power_treads",
	"item_orchid",
	"item_desolator",
	"item_aghanims_shard",
	"item_bloodthorn",
	"item_black_king_bar",
	"item_travel_boots",
	"item_sheepstick",
	"item_moon_shard",
	"item_ultimate_scepter_2",
	"item_travel_boots_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = {
	"item_hurricane_pike",
	"item_urn_of_shadows",
	"item_mjollnir",
	"item_magic_wand",
	"item_hand_of_midas",
	"item_urn_of_shadows",
	"item_greater_crit",
	"item_hand_of_midas",
	"item_greater_crit",
	"item_falcon_blade",
}
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local strafeAbility = SafeAbility(bot:GetAbilityByName("clinkz_strafe"), "clinkz_strafe", "clinkz")
local deathPactAbility = SafeAbility(bot:GetAbilityByName("clinkz_death_pact"), "clinkz_death_pact", "clinkz")
local burningBarrageAbility =
	SafeAbility(bot:GetAbilityByName("clinkz_burning_barrage"), "clinkz_burning_barrage", "clinkz")
local burningArmyAbility = SafeAbility(bot:GetAbilityByName("clinkz_burning_army"), "clinkz_burning_army", "clinkz")
local skeletonWalkAbility = SafeAbility(bot:GetAbilityByName("clinkz_wind_walk"), "clinkz_wind_walk", "clinkz")
local searingArrowsAbility =
	SafeAbility(bot:GetAbilityByName("clinkz_searing_arrows"), "clinkz_searing_arrows", "clinkz")
local strafeDesire
local deathPactDesire, deathPactTarget
local burningBarrageDesire, burningBarrageLocation
local burningArmyDesire, burningArmyLocation
local skeletonWalkDesire
local searingArrowsDesire, searingArrowsTarget
local botTarget
local isGoingOnSomeone
local isAttacking
local mpRatio
-- Death Pact charges (#94). Datafeed hero 56 (7.42): AbilityCharges 1/1/2/2, AbilityChargeRestoreTime 40. Game 063,
-- 7:56: three escape orders 18 s after a pact (HP up 0.52 -> 0.59 at 7:38), none cast: the API reports the spell
-- castable with no charge left, and ChargeTracker skips one-charge spells. A pact shows as the 45 s
-- modifier_clinkz_death_pact appearing or being refreshed.
local PACT_CHARGES = { 1, 1, 2, 2 }
local PACT_RESTORE = 40
local pactState = { n = nil, nextAt = nil, lastLeft = 0 }
-- Pure: one step of the charge count. n: charges before (nil = full), spent: a pact was seen this step.
-- Returns the new n and the time the next charge comes back (nil when full).
function X.PactChargeStep(n, nextAt, max, restore, now, spent)
	n = math.min(n or max, max)
	while nextAt ~= nil and now >= nextAt and n < max do
		n = n + 1
		nextAt = n < max and nextAt + restore or nil
	end
	if n >= max then
		nextAt = nil
	end
	if spent then
		n = math.max(0, n - 1)
		nextAt = nextAt or now + restore
	end
	return n, nextAt
end
-- Once per think, before any early return: charges left now.
function X.PactCharges()
	local level = deathPactAbility:GetLevel()
	if level < 1 then
		return 0
	end
	local left = Fu.GetModifierTime(bot, "modifier_clinkz_death_pact") or 0
	local spent = left > pactState.lastLeft + 1
	pactState.lastLeft = left
	local max = PACT_CHARGES[math.min(level, #PACT_CHARGES)]
	pactState.n, pactState.nextAt =
		X.PactChargeStep(pactState.n, pactState.nextAt, max, PACT_RESTORE, DotaTime(), spent)
	-- An order that never became a pact (game 063, 7:56: three escape orders, no HP gained): say so once.
	local order = pactState.order
	if spent then
		pactState.order = nil
	elseif order ~= nil and DotaTime() > order.at + 1 then
		pactState.order = nil
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f death-pact-unspent why=%s mode=%d rooted=%s charges=%d max=%d",
				DotaTime(),
				order.why,
				bot:GetActiveMode(),
				tostring(bot:IsRooted()),
				pactState.n,
				max
			)
		)
	end
	return pactState.n
end
-- Every Death Pact order goes through here (death-pact-unspent when no pact follows within 1 s).
function X.OrderPact(creep, why)
	if pactState.order == nil then
		pactState.order = { at = DotaTime(), why = why }
	end
	bot:Action_UseAbilityOnEntity(deathPactAbility, creep)
end
function X.HasPactCharge()
	return (pactState.n or 1) >= 1 and deathPactAbility:IsFullyCastable()
end
-- Pure: may a non-escape pact (why = heal | other | hunt) spend a charge? Game 064: heal pacts at 82-86% HP (t=2195,
-- 2431, 2597) used the charges, and at 15% HP (t=2624-2631) the escape pact had none (death-pact-skip
-- why=no-charge). The last charge is kept for an escape or a heal when HP is low: under 50% anything may use it.
-- Game 065, t=1004: a heal at 54% took the last charge, the escape pact had none at t=1022-1028 and he died at
-- 1030, so a heal on the last of two charges waits for 50% too. While the spell has one charge at most (levels 1-2,
-- datafeed: AbilityCharges 1/1/2/2) the pact is the spell's main use: a heal under 60% (the heal rule's own line)
-- and the damage/HP pact may spend it.
function X.PactSpendOk(why, charges, maxCharges, hp)
	if charges >= 2 or hp < 0.5 then
		return true
	end
	if why == "heal" then
		return maxCharges <= 1 and hp < 0.6
	end
	return maxCharges <= 1
end
-- The game's view of the rule above; logs a held-back pact at most every 10 s.
function X.CanSpendPact(why)
	local level = deathPactAbility:GetLevel()
	local maxCharges = PACT_CHARGES[math.max(1, math.min(level, #PACT_CHARGES))]
	local charges = pactState.n or maxCharges
	if X.PactSpendOk(why, charges, maxCharges, Fu.GetHP(bot)) then
		return true
	end
	if DotaTime() >= (bot._pactKeepLogAt or -999) then
		bot._pactKeepLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f death-pact-keep why=%s hp=%.2f charges=%d max=%d",
				DotaTime(),
				why,
				Fu.GetHP(bot),
				charges,
				maxCharges
			)
		)
	end
	return false
end
-- The reveal of an invisible hunt, measured 2.5 s later: did the target lose HP (hunt result=).
local huntReveal = nil
-- The scoreboard's death count for a player ID, nil when unreadable.
function X.HeroDeaths(pid)
	if pid == nil then
		return nil
	end
	local okD, deaths = pcall(GetHeroDeaths, pid)
	if okD and type(deaths) == "number" then
		return deaths
	end
	return nil
end
-- Pure: the hunt's result 2.5 s after the reveal (#94). died: the scoreboard says the player died since the reveal
-- (nil: unreadable, then the handle decides as before); handleAlive / seen: the target handle now; dmg: HP it lost
-- since the reveal. Games 064-067: 4 of 19 result=kill had no death of the target near then (064 t=2191, 2846,
-- 2877; 067 t=4027): a hero out of sight reads not-alive on its handle, so a kill needs the scoreboard.
function X.HuntResult(died, handleAlive, seen, dmg)
	if died == true then
		return "kill"
	end
	if died == nil and not handleAlive then
		return "kill"
	end
	if not handleAlive or not seen then
		return "lost"
	end
	return dmg > 0 and "hit" or "miss"
end
local function CheckHuntResult()
	if huntReveal == nil or DotaTime() < huntReveal.at + 2.5 then
		return
	end
	local reveal = huntReveal
	huntReveal = nil
	local target = reveal.target
	local dmg = 0
	local handleAlive = target ~= nil and not target:IsNull() and target:IsAlive()
	local seen = handleAlive and target:CanBeSeen()
	if seen then
		dmg = reveal.hp - target:GetHealth()
	end
	-- Died since the reveal: the scoreboard by player ID; without it, the player ID's alive flag (a null handle is a
	-- hero out of vision, not a kill, game 065).
	local died = nil
	local deathsNow = X.HeroDeaths(reveal.pid)
	if reveal.deaths ~= nil and deathsNow ~= nil then
		died = deathsNow > reveal.deaths
	elseif reveal.pid ~= nil then
		local okAlive, alive = pcall(IsHeroAlive, reveal.pid)
		if okAlive and type(alive) == "boolean" then
			died = not alive
		end
	end
	local result = X.HuntResult(died, handleAlive, seen, dmg)
	-- The hunt-end line carries the result: kept on the running hunt, or printed now for a hunt already let go.
	local count = bot._huntCount
	if count ~= nil and count.revealed and count.hit == nil then
		count.hit = result
	elseif reveal.count ~= nil then
		reveal.count.hit = result
		pcall(print, X.FormatHuntEnd(DotaTime(), reveal.count))
	end
	pcall(
		print,
		string.format(
			"[SHy-CLINKZ] t=%.0f hunt result=%s target=%s dmg=%d by=%s",
			DotaTime(),
			result,
			reveal.name,
			math.max(0, math.floor(dmg)),
			reveal.by
		)
	)
end
function X.SkillsComplement()
	pcall(X.PactCharges)
	pcall(CheckHuntResult)
	pcall(X.CountHuntModes)
	if Fu.CanNotUseAbility(bot) then
		return
	end
	local context = AbilityContext.Build(bot)
	isGoingOnSomeone = context.isEngaging
	isAttacking = Fu.IsAttacking(bot)
	mpRatio = context.mp
	botTarget = context.target
	-- Escape pact first: it doesn't break Skeleton Walk, and the hunt or the attack spells must not hold it back.
	local escapePactDesire, escapePactTarget = X.ConsiderEscapePact()
	if escapePactDesire > 0 then
		X.OrderPact(escapePactTarget, "escape")
		return
	end
	local okH, hunted = pcall(X.HuntStep)
	-- The outpost hold's heartbeat (mode_outpost_generic.lua): it holds while Skeleton Walk is up, the hunt has a
	-- target and this step ran in the last 1.5 s. A think skipped above (silence, hex, a cast) lets it lapse.
	bot._huntBeatAt = okH and hunted and bot._huntTarget ~= nil and DotaTime() or nil
	if okH and hunted then
		return
	end
	if not okH then
		bot._clinkzHuntUntil = nil
		X.NoteHuntEnd("error")
		if DotaTime() >= (bot._huntErrAt or -999) then
			bot._huntErrAt = DotaTime() + 10
			pcall(print, string.format("[SHy-CLINKZ] t=%.0f hunt error %s", DotaTime(), tostring(hunted)))
		end
	end
	skeletonWalkDesire = X.ConsiderSkeletonWalk()
	if skeletonWalkDesire > 0 then
		-- Soul Ring first when he has it (maintainer's hunt), so the walk and the reveal have mana.
		local ring = X.ReadyItem("item_soul_ring")
		if ring ~= nil and Fu.GetHP(bot) > 0.4 then
			X.LogHunt("soul-ring", nil)
			bot:Action_UseAbility(ring)
			bot:ActionQueue_UseAbility(skeletonWalkAbility)
			return
		end
		bot:Action_UseAbility(skeletonWalkAbility)
		return
	end
	searingArrowsDesire, searingArrowsTarget = X.ConsiderSearingArrows()
	if searingArrowsDesire > 0 then
		bot:Action_UseAbilityOnEntity(searingArrowsAbility, searingArrowsTarget)
		return
	end
	burningBarrageDesire, burningBarrageLocation = X.ConsiderBurningBarrage()
	if burningBarrageDesire > 0 then
		-- Every Barrage is logged (#94): strafe= must be false and since-strafe= longer than Strafe lasts.
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f barrage strafe=%s since-strafe=%.1f enemies=%d",
				DotaTime(),
				tostring(bot:HasModifier("modifier_clinkz_strafe")),
				math.min(DotaTime() - (bot._strafeAt or -999), 99),
				#Fu.GetEnemiesNearLoc(burningBarrageLocation, 400)
			)
		)
		bot:Action_UseAbilityOnLocation(burningBarrageAbility, burningBarrageLocation)
		return
	end
	strafeDesire = X.ConsiderStrafe()
	if strafeDesire > 0 then
		bot._strafeAt = DotaTime()
		bot:Action_UseAbility(strafeAbility)
		return
	end
	deathPactDesire, deathPactTarget = X.ConsiderDeathPact()
	if deathPactDesire > 0 then
		X.OrderPact(deathPactTarget, "other")
		return
	end
	burningArmyDesire, burningArmyLocation = X.ConsiderBurningArmy()
	if burningArmyDesire > 0 then
		bot:Action_UseAbilityOnLocation(burningArmyAbility, burningArmyLocation)
		return
	end
end
-- The maintainer's Clinkz hunt (#94): Soul Ring, Skeleton Walk, eat the biggest creep in range while invisible
-- (Death Pact doesn't break Skeleton Walk, datafeed), walk point blank to the target, then reveal with Orchid /
-- Bloodthorn and Strafe and shoot. Burning Barrage is for groups.
function X.ReadyItem(name)
	local slot = bot:FindItemSlot(name)
	if slot < 0 or slot > 5 then
		return nil
	end
	local item = bot:GetItemInSlot(slot)
	if item ~= nil and not item:IsNull() and item:IsFullyCastable() then
		return item
	end
	return nil
end
-- name: printed when the target handle is nil or gone (game 065: a hero out of vision reads IsNull()).
function X.LogHunt(step, target, name)
	if DotaTime() < (bot._huntLogAt or -999) and step == bot._huntLogStep then
		return
	end
	bot._huntLogAt = DotaTime() + 3
	bot._huntLogStep = step
	local shown = name or "-"
	if target ~= nil and not target:IsNull() then
		shown = (string.gsub(target:GetUnitName(), "npc_dota_hero_", ""))
	end
	pcall(
		print,
		string.format("[SHy-CLINKZ] t=%.0f hunt step=%s target=%s hp=%.2f", DotaTime(), step, shown, Fu.GetHP(bot))
	)
end
-- Lock a hunt target and keep its player ID and name. Game 065: once out of vision the enemy handle reads IsNull()
-- (t=2001 Zeus' Heavenly Jump, t=2353 Alchemist's Blink), so the handle alone can't say who it was or whether it
-- is alive, and the wait-unseen grace never ran.
function X.LockHuntTarget(unit)
	bot._huntTarget, bot._huntGoneAt = unit, nil
	local okId, pid = pcall(unit.GetPlayerID, unit)
	bot._huntPid = okId and pid or nil
	bot._huntName = (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
	X.StartHuntCount(bot._huntName)
end
-- Mode changes during one hunt (#94, game 067 item 13): from the lock on a target (X.LockHuntTarget) until the hunt
-- lets it go (bot._huntTarget cleared: after the reveal's first hits, a drop, a cancel, a tower skip). The [SHy-HUNT]
-- trace (bots/lib/systems/hunt_trace.lua) runs for the whole Skeleton Walk, also a walk used for travel 5000-14000
-- away (game 067 t=2038, 2507, 3930), so its changes= mixes travel flips into the hunt's. One line per hunt:
-- the hunt-end line below (flips=, path=<mode>><mode>..., the first 8 modes). It replaces the hunt modes line.
-- count: { name, mode, changes, at, path }; returns true when the mode changed.
function X.HuntModeStep(count, mode, modeName)
	if mode == count.mode then
		return false
	end
	count.mode = mode
	count.changes = count.changes + 1
	if #count.path < 8 then
		count.path[#count.path + 1] = modeName
	end
	return true
end
-- One line per hunt (#94, game 063 item: "24 hunts, 0 hits, about 4 mode changes each" was read off the [SHy-HUNT]
-- trace, which counts every Skeleton Walk, also walks with no hunt; games 064-068 had 32 reveals: 15 kills with a
-- death line, 11 hits, 4 "kills" of a target that only left vision, 1 lost, 1 miss; and game 068 about one mode change
-- per locked hunt). From the lock (X.LockHuntTarget) until the hunt lets its target
-- go; a revealed hunt is printed when its result is known (2.5 s after the reveal):
--   [SHy-CLINKZ] t= hunt-end target= why= hit= flips= lasted= path=
-- why: the first reason noted (X.NoteHuntEnd): revealed | backup | outnumbered | tower | invis-gone | no-walk (the
-- walk never came up) | target-gone | lost-sight | timeout | too-far | low-hp | retarget | died | error | other.
-- hit: kill | hit | miss | lost (X.HuntResult) after a reveal, none without one. flips: mode changes while locked.
-- lasted: lock to end; 0.0 is a hunt dropped in the think that locked it.
function X.FormatHuntEnd(now, count)
	return string.format(
		"[SHy-CLINKZ] t=%.0f hunt-end target=%s why=%s hit=%s flips=%d lasted=%.1f path=%s",
		now,
		count.name or "-",
		count.why or "other",
		count.hit or (count.revealed and "-" or "none"),
		count.changes,
		(count.endAt or now) - count.at,
		table.concat(count.path, ">")
	)
end
-- The first reason a hunt ends with (later ones, like the timeout after a reveal's hits, don't replace it).
function X.NoteHuntEnd(why)
	local count = bot._huntCount
	if count ~= nil and count.why == nil then
		count.why = why
	end
end
function X.EndHuntCount(why)
	local count = bot._huntCount
	if count == nil then
		return
	end
	bot._huntCount = nil
	if count.why == nil then
		count.why = why
	end
	if count.why == "invis-gone" and not count.walked then
		count.why = "no-walk"
	end
	count.endAt = DotaTime()
	-- Revealed and the result not in yet: CheckHuntResult prints it.
	if count.revealed and count.hit == nil and huntReveal ~= nil and huntReveal.count == nil then
		huntReveal.count = count
		return
	end
	pcall(print, X.FormatHuntEnd(DotaTime(), count))
end
function X.StartHuntCount(name)
	local count = bot._huntCount
	if count ~= nil and count.name == name then
		-- The same hero locked again in the same think it was dropped (HuntTarget: a timeout or too-far, then the
		-- re-pick): the hunt goes on, so the drop's reason is not its end.
		if not count.revealed then
			count.why = nil
		end
		return
	end
	X.EndHuntCount("retarget")
	local mode = bot:GetActiveMode()
	bot._huntCount = {
		name = name,
		mode = mode,
		changes = 0,
		at = DotaTime(),
		path = { RoamStats.ModeName(mode) },
		-- Locked during the walk (engage-target hunts): no-walk / hunt invis-gone need to know the walk was up.
		walked = bot:HasModifier("modifier_clinkz_wind_walk"),
	}
end
-- Why the outpost hold let another mode in during a live, unrevealed hunt (#94, game 068 t=3610-3616: outpost ->
-- attack -> outpost -> attack 500-967 from Zeus, then the walk ended on an attack on the Radiant Ancient with no
-- reveal; the log can't say which hold input lapsed). At most every 2 s:
--   [SHy-CLINKZ] t= hunt flip to=<mode> desire= beat=<s since the hunt step ran> hold=<s left on the short hold>
--   off=<s left on the no-hunt pause> tgt=seen|unseen|dead|null hp= outpost=<its last desire>@<s ago>
function X.LogHuntFlip(count, modeName)
	if count.revealed or modeName == "outpost" or not bot:HasModifier("modifier_clinkz_wind_walk") then
		return
	end
	local now = DotaTime()
	if now < (bot._huntFlipLogAt or -999) then
		return
	end
	bot._huntFlipLogAt = now + 2
	local target = bot._huntTarget
	local tgt = "null"
	if target ~= nil and not target:IsNull() then
		tgt = not target:IsAlive() and "dead" or (target:CanBeSeen() and "seen" or "unseen")
	end
	pcall(
		print,
		string.format(
			"[SHy-CLINKZ] t=%.0f hunt flip target=%s to=%s desire=%.2f beat=%.1f busy=%s hold=%.1f off=%.1f tgt=%s hp=%.2f outpost=%.2f@%.1f",
			now,
			count.name or "-",
			modeName,
			bot:GetActiveModeDesire(),
			math.min(99, now - (bot._huntBeatAt or -999)),
			-- beat= over 1.5 with busy=true: the hunt step was blocked (silence, stun, a cast, a queued order); with
			-- busy=false the spell think was not reached.
			tostring(Fu.CanNotUseAbility(bot)),
			(bot._clinkzHuntUntil or now) - now,
			math.max(0, (bot._huntOffUntil or now) - now),
			tgt,
			Fu.GetHP(bot),
			bot._outpostLastDesire or -1,
			math.min(99, now - (bot._outpostLastDesireAt or -999))
		)
	)
end
function X.CountHuntModes()
	local count = bot._huntCount
	if count == nil then
		return
	end
	if not bot:IsAlive() then
		X.EndHuntCount("died")
		return
	end
	if bot._huntTarget == nil then
		X.EndHuntCount("other")
		return
	end
	local modeName = RoamStats.ModeName(bot:GetActiveMode())
	if X.HuntModeStep(count, bot:GetActiveMode(), modeName) then
		X.LogHuntFlip(count, modeName)
	end
end
-- Tower pause (#94, game 067 t=3033-3047): a skip-tower ends the hunt and pauses new ones for 5 s, but the outpost
-- hold ended with it, and Valve's attack mode (0.95; Clinkz is not on the attack override list) and push_tower_bot
-- (0.55) took turns every second on the same target under its tower (12 mode changes). Now the hold stays for the
-- pause while Skeleton Walk is up: he steps out of the tower's range (to 1150 from it, toward our fountain) or
-- stands where he was, invisible, until the pause ends. It ends early (why=) when he is under 35% HP, a hero hit
-- him in the last second, the enemy has more heroes near him, the target died or left the tower (1000+ from it),
-- or the tower is gone. o: now, untilAt, hp, hit, outnumbered, targetAlive, towerValid, targetTowerDist.
X.TOWER_HOLD_LEAVE = 1000
function X.TowerHoldEndWhy(o)
	if o.now >= o.untilAt then
		return "time"
	end
	if o.hp < 0.35 then
		return "low-hp"
	end
	if o.hit then
		return "hit"
	end
	if o.outnumbered then
		return "outnumbered"
	end
	if not o.targetAlive then
		return "target-gone"
	end
	if not o.towerValid then
		return "tower-gone"
	end
	if (o.targetTowerDist or 0) > X.TOWER_HOLD_LEAVE then
		return "left-tower"
	end
	return nil
end
-- [SHy-CLINKZ] hunt step=tower-hold-end why= target= held=: every tower-hold gets one (also when the walk ends).
function X.EndTowerHold(why)
	local pause = bot._huntTowerPause
	if pause == nil then
		return
	end
	bot._huntTowerPause = nil
	pcall(
		print,
		string.format(
			"[SHy-CLINKZ] t=%.0f hunt step=tower-hold-end why=%s target=%s held=%.1f",
			DotaTime(),
			why,
			pause.name or "-",
			DotaTime() - pause.at
		)
	)
end
-- Returns true when it holds (an order given).
function X.TowerHoldStep()
	local pause = bot._huntTowerPause
	if pause == nil then
		return false
	end
	local target, tower = pause.target, pause.tower
	local targetAlive = target ~= nil and not target:IsNull() and target:IsAlive()
	local towerValid = Fu.IsValidBuilding(tower)
	local why = X.TowerHoldEndWhy({
		now = DotaTime(),
		untilAt = pause.untilAt,
		hp = Fu.GetHP(bot),
		hit = bot:WasRecentlyDamagedByAnyHero(1.0),
		outnumbered = #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200) > #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200),
		targetAlive = targetAlive,
		towerValid = towerValid,
		targetTowerDist = targetAlive and towerValid and GetUnitToUnitDistance(target, tower) or 0,
	})
	if why ~= nil then
		X.EndTowerHold(why)
		return false
	end
	bot._clinkzHuntUntil = DotaTime() + 0.6
	if GetUnitToUnitDistance(bot, tower) < 1150 then
		bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), 1150))
	else
		bot:Action_MoveToLocation(pause.stand)
	end
	return true
end
-- The locked target's handle went null: find the same hero again by player ID (a visible hero gets a live handle).
function X.RefindHuntTarget()
	local locked = bot._huntTarget
	if locked == nil or not locked:IsNull() or bot._huntPid == nil then
		return locked
	end
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and enemyHero:GetPlayerID() == bot._huntPid
		then
			if bot._huntPrey == locked then
				bot._huntPrey = enemyHero
			end
			bot._huntTarget = enemyHero
			X.LogHunt("refind", enemyHero)
			return enemyHero
		end
	end
	return locked
end
-- Is the hero (player ID) alive? Read from the handle while it is live, else from the player ID.
function X.HuntTargetAlive(locked)
	if locked == nil then
		return false
	end
	if not locked:IsNull() then
		return locked:IsAlive()
	end
	if bot._huntPid == nil then
		return false
	end
	local okAlive, alive = pcall(IsHeroAlive, bot._huntPid)
	return okAlive and alive == true
end
-- No new hunt on the hero just dropped (target-gone / lost-sight) for 6 s. Game 065, t=904-910: a drop on Hoodwink
-- (drop-target-gone target=-), the same hero picked again 3 s later, six mode changes in the walk.
function X.HuntSkipped(unit)
	if bot._huntSkipPid == nil or DotaTime() >= (bot._huntSkipUntil or -999) then
		return false
	end
	local okId, pid = pcall(unit.GetPlayerID, unit)
	if okId and pid == bot._huntSkipPid then
		X.LogHunt("skip-repick", unit)
		return true
	end
	return false
end
-- A lone enemy hero worth a hunt (#94, maintainer): visible, within 2500, no other enemy hero within 1200 of it
-- and none of its towers within 900. Clinkz above 60% HP, not retreating, with mana for the walk, a pact and the
-- silence (game files: Skeleton Walk 80/105/130 mana, 35/40/45s, +25/35/45% speed; Death Pact 50), and Strafe or
-- a silence item ready. The weakest such hero. Not for 15s after a cancelled hunt.
function X.FindPrey()
	if
		Fu.GetHP(bot) < 0.6
		or Fu.IsRetreating(bot)
		or DotaTime() < (bot._huntOffUntil or -999)
		or bot:GetMana() < skeletonWalkAbility:GetManaCost() + 150
		or not (strafeAbility:IsFullyCastable() or X.ReadyItem("item_bloodthorn") or X.ReadyItem("item_orchid"))
	then
		return nil
	end
	local best, bestHp = nil, 2
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.CanBeAttacked(enemyHero)
			and GetUnitToUnitDistance(bot, enemyHero) <= 2500
			and Fu.GetHP(enemyHero) < bestHp
			and #Fu.GetEnemiesNearLoc(enemyHero:GetLocation(), 1200) <= 1
			and #(enemyHero:GetNearbyTowers(900, false) or {}) == 0
			and not X.HuntSkipped(enemyHero)
		then
			best, bestHp = enemyHero, Fu.GetHP(enemyHero)
		end
	end
	return best
end
-- A hunt on a lone hero always ends with one line (#94, game 051: 12 or more of 20 hunts had none, so the log
-- could not say why they ended). why = revealed | invis-gone | target-gone | lost-sight | timeout | too-far |
-- low-hp | outnumbered | tower. keepTarget: the reveal keeps its target for the first hits.
function X.EndHunt(why, keepTarget)
	X.NoteHuntEnd(why)
	local prey = bot._huntPrey
	if prey ~= nil then
		local known = Fu.IsValidHero(prey)
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f hunt end why=%s target=%s dist=%d lasted=%.0f",
				DotaTime(),
				why,
				not prey:IsNull() and (string.gsub(prey:GetUnitName(), "npc_dota_hero_", "")) or bot._huntName or "-",
				known and GetUnitToUnitDistance(bot, prey) or -1,
				DotaTime() - (bot._huntLockAt or DotaTime())
			)
		)
	end
	bot._huntPrey, bot._huntLockFor, bot._huntRange = nil, nil, nil
	if not keepTarget then
		bot._huntTarget = nil
	end
end
-- The hero to hunt while invisible: the engage target, else the weakest hero within 1400 that isn't covered
-- by more enemies than we have near. Kept for 6s (game 048: the target changed while he walked).
function X.HuntTarget()
	local locked = X.RefindHuntTarget()
	if
		Fu.IsValidHero(locked)
		and locked:CanBeSeen()
		and DotaTime() - (bot._huntLockAt or -999) < (bot._huntLockFor or 6)
		and GetUnitToUnitDistance(bot, locked) < (bot._huntRange or 1600)
		and Fu.GetHP(bot) >= 0.35
	then
		bot._huntGoneAt = nil
		return locked
	end
	-- Alive but out of reach for a moment (Phase Shift, a blink out of vision): wait for it, up to 2.5 s, with the
	-- lock and the hold kept. Game 064, t=2596-2603: Puck in Phase Shift dropped the hunt twice (drop-target-gone), it
	-- restarted every think and the mode flipped attack <-> outpost 6 times; the reveal on her came 2 s later anyway.
	-- A null handle (out of vision, game 065) is alive when its player ID says so.
	local alive = X.HuntTargetAlive(locked)
	if
		alive
		and not Fu.IsValidHero(locked)
		and DotaTime() - (bot._huntLockAt or -999) < (bot._huntLockFor or 6)
		and Fu.GetHP(bot) >= 0.35
	then
		bot._huntGoneAt = bot._huntGoneAt or DotaTime()
		if DotaTime() - bot._huntGoneAt < 2.5 then
			return locked, true
		end
	end
	local goneFor = bot._huntGoneAt ~= nil and DotaTime() - bot._huntGoneAt or 0
	bot._huntGoneAt = nil
	if locked ~= nil then
		local why = "timeout"
		if not alive then
			why = "target-gone"
		elseif goneFor >= 2.5 then
			-- Waited 2.5 s for it (above): IsValidHero is false while unseen or invulnerable.
			why = (locked:IsNull() or not locked:CanBeSeen()) and "lost-sight" or "target-gone"
		elseif not Fu.IsValidHero(locked) then
			why = "target-gone"
		elseif not locked:CanBeSeen() then
			why = "lost-sight"
		elseif Fu.GetHP(bot) < 0.35 then
			why = "low-hp"
		elseif GetUnitToUnitDistance(bot, locked) >= (bot._huntRange or 1600) then
			why = "too-far"
		end
		if bot._huntPrey ~= nil then
			X.EndHunt(why)
		else
			-- A hunt on the engage target (no hunt start line): say why the hold ends. The locked target's name too
			-- (game 064: drop lines printed target=-, so a re-hunt on the same hero could not be told apart).
			X.NoteHuntEnd(why)
			X.LogHunt("drop-" .. why, locked, bot._huntName)
		end
		-- Really gone (dead, or unseen for 2.5 s): no new hunt for 2.5 s. Game 064: a target-gone end set no pause,
		-- the next think picked a target again and the hold came back on (attack <-> outpost every ~0.5 s).
		-- And not the same hero for 6 s (X.HuntSkipped).
		if why == "target-gone" or why == "lost-sight" then
			bot._huntOffUntil = math.max(bot._huntOffUntil or -999, DotaTime() + 2.5)
			if bot._huntPid ~= nil then
				bot._huntSkipPid, bot._huntSkipUntil = bot._huntPid, DotaTime() + 6
			end
		end
	end
	bot._huntTarget, bot._huntPrey, bot._huntLockFor, bot._huntRange = nil, nil, nil, nil
	-- No new target for 15s after a cancelled hunt (else the same hero is picked again next think).
	if Fu.GetHP(bot) < 0.5 or Fu.IsRetreating(bot) or DotaTime() < (bot._huntOffUntil or -999) then
		return nil
	end
	local best, bestHp = nil, 2
	-- Not farther than 2600, so the lock below (distance + 600, at most 3200) keeps it: game 063, 7 of the 24
	-- walks started 4000-14000 from the target and flipped up to 12 times.
	if
		isGoingOnSomeone
		and Fu.IsValidHero(botTarget)
		and not Fu.IsSuspiciousIllusion(botTarget)
		and GetUnitToUnitDistance(bot, botTarget) <= 2600
	then
		if not X.HuntSkipped(botTarget) then
			best = botTarget
		end
	else
		local alliesNear = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200)
		for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1400, true, BOT_MODE_NONE) or {}) do
			if
				Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and Fu.CanBeAttacked(enemyHero)
				and Fu.GetHP(enemyHero) < bestHp
				and #Fu.GetEnemiesNearLoc(enemyHero:GetLocation(), 900) <= alliesNear
				and not X.HuntSkipped(enemyHero)
			then
				best, bestHp = enemyHero, Fu.GetHP(enemyHero)
			end
		end
	end
	if best ~= nil then
		X.LockHuntTarget(best)
		bot._huntLockAt = DotaTime()
		-- Keep the target for the walk (game 063, t=925: picked at 1837, the 1600 lock range dropped it at once; with
		-- the outpost hold on he is not "going on someone", so no re-pick until the attack mode took over again, four
		-- mode flips on the way in). 20 s and 600 more than the distance now, at most 3200.
		bot._huntLockFor = 20
		bot._huntRange = math.min(3200, math.max(1600, GetUnitToUnitDistance(bot, best) + 600))
	end
	return best
end
-- Returns true when it gave an order. In any mode while invisible (#94, game 048: 61 approaches, 2 reveals;
-- at 44:30 he showed himself at the edge of his range and the target walked out of the skeletons' attacks).
-- He walks to a point 150 past the target on its way home (its escape path), then hex, Strafe and shoot from
-- point blank. bot._clinkzHuntUntil keeps the outpost mode holding the other modes' orders meanwhile.
function X.HuntStep()
	if not bot:HasModifier("modifier_clinkz_wind_walk") then
		-- Just revealed: keep the other modes out until the first hit takes HP off the target (at most 1.2 s).
		-- Game 063: the 0.5 s hold ran out during the attack, the attack mode took over and the walk was gone
		-- with no hit (t=869, reveal at 194, no damage).
		local reveal = huntReveal
		if
			reveal ~= nil
			and DotaTime() < reveal.at + 1.2
			and reveal.target ~= nil
			and not reveal.target:IsNull()
			and reveal.target:IsAlive()
			and reveal.target:GetHealth() >= reveal.hp
		then
			bot._clinkzHuntUntil = DotaTime() + 0.2
			-- Only when the attack order was replaced: a repeat of the same order keeps the swing going.
			if bot:GetAttackTarget() ~= reveal.target then
				bot:Action_AttackUnit(reveal.target, true)
			end
			return true
		end
		-- The walk ended on a live hunt before the reveal (games 064 t=2430, 067 t=1506, 068 t=3616: an attack while
		-- the hold had lapsed): what he was doing, so the next game names the order that broke it.
		local count = bot._huntCount
		if bot._huntTarget ~= nil and count ~= nil and count.walked and not count.revealed then
			local attackTarget = bot:GetAttackTarget()
			pcall(
				print,
				string.format(
					"[SHy-CLINKZ] t=%.0f hunt invis-gone target=%s mode=%s act=%s atk=%s since-attack=%.1f lasted=%.1f",
					DotaTime(),
					count.name or "-",
					RoamStats.ModeName(bot:GetActiveMode()),
					tostring(bot:GetCurrentActionType()),
					attackTarget ~= nil
							and not attackTarget:IsNull()
							and (string.gsub(attackTarget:GetUnitName(), "npc_dota_", ""))
						or "-",
					math.min(99, GameTime() - (bot:GetLastAttackTime() or -999)),
					DotaTime() - count.at
				)
			)
		end
		X.EndHunt("invis-gone")
		bot._huntTarget = nil
		X.EndTowerHold("invis-gone")
		return false
	end
	if bot._huntCount ~= nil then
		bot._huntCount.walked = true
	end
	-- Invisible: a pact on the biggest creep in range first (heal + max HP, keeps him invisible).
	if X.HasPactCharge() and not bot:HasModifier("modifier_clinkz_death_pact") then
		local creep = GetMostHPCreepLevel(
			bot:GetNearbyCreeps(deathPactAbility:GetCastRange(), true),
			deathPactAbility:GetSpecialValueInt("creep_level")
		)
		if creep ~= nil and not creep:IsAncientCreep() and X.CanSpendPact("hunt") then
			X.LogHunt("pact", nil)
			-- The cast must not drop the hunt hold (the attack mode took over during it).
			if bot._huntTarget ~= nil then
				bot._clinkzHuntUntil = DotaTime() + 0.6
			end
			X.OrderPact(creep, "hunt")
			return true
		end
	end
	if X.TowerHoldStep() then
		return true
	end
	local target, waiting = X.HuntTarget()
	if target == nil then
		bot._clinkzHuntUntil = nil
		return false
	end
	-- The target is alive but can't be seen or hit for now: no order, he stays invisible where he is, the hold stays.
	if waiting then
		bot._clinkzHuntUntil = DotaTime() + 0.3
		-- The outpost hold's whole-walk rule reads this while the locked handle is null (out of vision).
		bot._huntWaitUntil = DotaTime() + 1.5
		if DotaTime() >= (bot._huntWaitLogAt or -999) then
			bot._huntWaitLogAt = DotaTime() + 3
			X.LogHunt("wait-unseen", target, bot._huntName)
		end
		-- No order here, so an attack order another mode left keeps running and would end the walk (Skeleton Walk
		-- lasts "until the moment he attacks or uses items", datafeed hero 56). Stop it. Unconfirmed cause: a guard
		-- for the pre-reveal walk ends above (hunt invis-gone), logged when it fires.
		local attackTarget = bot:GetAttackTarget()
		if attackTarget ~= nil and not attackTarget:IsNull() and attackTarget ~= target then
			bot:Action_ClearActions(true)
			if DotaTime() >= (bot._huntWaitClearLogAt or -999) then
				bot._huntWaitClearLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-CLINKZ] t=%.0f hunt step=wait-clear target=%s unit=%s",
						DotaTime(),
						bot._huntName or "-",
						(string.gsub(attackTarget:GetUnitName(), "npc_dota_", ""))
					)
				)
			end
		end
		return true
	end
	-- A hunt on a lone hero ends when it gets backup (maintainer): another enemy hero within 1200 of the target
	-- before the reveal. He stays invisible and the modes take over; no new hunt for 15s.
	if bot._huntPrey == target and #Fu.GetEnemiesNearLoc(target:GetLocation(), 1200) >= 2 then
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f hunt cancel why=backup target=%s dist=%d",
				DotaTime(),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				GetUnitToUnitDistance(bot, target)
			)
		)
		X.NoteHuntEnd("backup")
		bot._huntTarget, bot._huntPrey, bot._huntLockFor, bot._huntRange = nil, nil, nil, nil
		bot._huntOffUntil = DotaTime() + 15
		bot._clinkzHuntUntil = nil
		return false
	end
	-- Outnumbered around Clinkz (the ally list includes him): no hunt.
	-- A real cancel: no new hunt for 5 s (game 063: this check ended the hunt with no pause, the attack mode
	-- picked the same target next think and the hunt started again, flipping outpost <-> attack).
	if #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200) > #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200) then
		if bot._huntPrey == nil then
			X.LogHunt("cancel-outnumbered", target)
		end
		X.EndHunt("outnumbered")
		bot._huntTarget = nil
		bot._huntOffUntil = DotaTime() + 5
		bot._clinkzHuntUntil = nil
		return false
	end
	local distance = GetUnitToUnitDistance(bot, target)
	if distance > 200 then
		local toFountain = Fu.GetEnemyFountain() - target:GetLocation()
		local ambush = target:GetLocation() + toFountain:Normalized() * 150
		-- Not into an enemy tower's range (700, plus a margin).
		for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
			if Fu.IsValidBuilding(tower) and GetUnitToLocationDistance(tower, ambush) < 850 then
				X.LogHunt("skip-tower", target)
				X.EndHunt("tower")
				bot._huntTarget = nil
				-- A real cancel: no new hunt for 5 s, like cancel-outnumbered. Game 065, t=659-664: no pause, the
				-- next think picked Hoodwink again, skip-tower <-> approach and farm <-> outpost 4 times.
				bot._huntOffUntil = DotaTime() + 5
				-- And the outpost hold stays for those 5 s, out of the tower's range (X.TowerHoldStep).
				bot._huntTowerPause = {
					target = target,
					tower = tower,
					name = (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
					at = DotaTime(),
					untilAt = bot._huntOffUntil,
					stand = bot:GetLocation(),
				}
				X.LogHunt("tower-hold", target)
				bot._clinkzHuntUntil = nil
				return X.TowerHoldStep()
			end
		end
		-- 0.6 s: a think skipped by a cast or the heavy-think throttle must not let the other modes in.
		bot._clinkzHuntUntil = DotaTime() + 0.6
		X.LogHunt("approach", target)
		bot:Action_MoveToLocation(ambush)
		return true
	end
	-- Searing Arrows on for the hunt's hits (maintainer): the first attack comes before the arrow rules run.
	if searingArrowsAbility:IsTrained() and not searingArrowsAbility:GetAutoCastState() then
		searingArrowsAbility:ToggleAutoCast()
	end
	local hex = X.ReadyItem("item_bloodthorn") or X.ReadyItem("item_orchid")
	local step = nil
	if hex ~= nil and Fu.CanCastOnNonMagicImmune(target) then
		step = "reveal-" .. hex:GetName()
		-- The item ends the invisibility, so HuntStep stops next think: queue the first hit now.
		bot:Action_UseAbilityOnEntity(hex, target)
		bot:ActionQueue_AttackUnit(target, true)
	elseif strafeAbility:IsFullyCastable() then
		step = "reveal-strafe"
		bot._strafeAt = DotaTime()
		bot:Action_UseAbility(strafeAbility)
	else
		step = "reveal-attack"
		bot:Action_AttackUnit(target, true)
	end
	X.LogHunt(step, target)
	if DotaTime() >= (bot._huntRevealLogAt or -999) then
		bot._huntRevealLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f hunt reveal dist=%d target=%s by=%s",
				DotaTime(),
				distance,
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				step
			)
		)
	end
	X.EndHunt("revealed", true)
	-- The target stays locked for the first hits (after Strafe he is still invisible and comes back here).
	bot._huntLockAt, bot._huntLockFor = DotaTime(), 3
	if huntReveal == nil then
		local okId, pid = pcall(target.GetPlayerID, target)
		pid = okId and pid or nil
		if bot._huntCount ~= nil then
			bot._huntCount.revealed = true
		end
		huntReveal = {
			target = target,
			pid = pid,
			deaths = X.HeroDeaths(pid),
			name = (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			hp = target:GetHealth(),
			at = DotaTime(),
			by = step,
		}
	end
	-- Keep the other modes out until the first hit lands (renewed above while the hit is pending).
	bot._clinkzHuntUntil = DotaTime() + 0.5
	return true
end
function X.ConsiderStrafe()
	if not strafeAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	local attackRange = bot:GetAttackRange()
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, attackRange)
			and not Fu.IsChasingTarget(bot, botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			local enemiesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsFarming(bot) then
		if isAttacking then
			local nearbyNeutralCreeps = bot:GetNearbyNeutralCreeps(1000)
			if
				nearbyNeutralCreeps ~= nil
				and (#nearbyNeutralCreeps >= 3 or #nearbyNeutralCreeps >= 2 and nearbyNeutralCreeps[1]:IsAncientCreep())
			then
				if skeletonWalkAbility:IsTrained() then
					if
						Fu.GetManaAfter(strafeAbility:GetManaCost()) * bot:GetMana() > skeletonWalkAbility:GetManaCost()
					then
						return BOT_ACTION_DESIRE_HIGH
					end
				else
					if mpRatio > 0.25 then
						return BOT_ACTION_DESIRE_HIGH
					end
				end
			end
			local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
			if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 4 then
				if skeletonWalkAbility:IsTrained() then
					if
						Fu.GetManaAfter(strafeAbility:GetManaCost()) * bot:GetMana() > skeletonWalkAbility:GetManaCost()
					then
						return BOT_ACTION_DESIRE_HIGH
					end
				else
					if mpRatio > 0.25 then
						return BOT_ACTION_DESIRE_HIGH
					end
				end
			end
		end
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 4 then
			if skeletonWalkAbility:IsTrained() then
				if Fu.GetManaAfter(strafeAbility:GetManaCost()) * bot:GetMana() > skeletonWalkAbility:GetManaCost() then
					return BOT_ACTION_DESIRE_HIGH
				end
			else
				if mpRatio > 0.25 then
					return BOT_ACTION_DESIRE_HIGH
				end
			end
		end
	end
	if Fu.IsDoingRoshan(bot) or Fu.IsDoingTormentor(bot) then
		if
			(Fu.IsRoshan(botTarget) or Fu.IsTormentor(botTarget))
			and Fu.IsInRange(bot, botTarget, attackRange)
			and Fu.IsHittingRoshan(bot)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Escape (#94, game 050 10:47-10:53: he ran with Skeleton Walk from Lich and Tinker and died with no pact). Game
-- files (7.42): charges 1/1/2/2, no cooldown, 700 range, +175-400 HP; it doesn't end Skeleton Walk. Hurt under
-- 60% with an enemy hero within 900 while retreating, just hit or rooted: eat the biggest creep in range, pact up or
-- not. Checked before his other spells: game 063, 8:18-8:25, rooted at 17% HP he fought back with Searing Arrows
-- (checked first) and died with the charge back. A unit-target spell, so a root doesn't stop it.
function X.ConsiderEscapePact()
	if deathPactAbility:GetLevel() < 1 or Fu.GetHP(bot) >= 0.6 then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if not (Fu.IsRetreating(bot) or bot:WasRecentlyDamagedByAnyHero(2.0) or bot:IsRooted()) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local enemiesNear = math.max(
		#(bot:GetNearbyHeroes(900, true, BOT_MODE_NONE) or {}),
		#(Fu.GetEnemiesNearLoc(bot:GetLocation(), 900) or {})
	)
	if enemiesNear < 1 then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local why = nil
	local creep = nil
	if not X.HasPactCharge() then
		why = "no-charge"
	else
		creep = GetMostHPCreepLevel(
			bot:GetNearbyCreeps(deathPactAbility:GetCastRange(), true),
			deathPactAbility:GetSpecialValueInt("creep_level")
		)
		if creep == nil or creep:IsAncientCreep() then
			why = "no-creep"
		end
	end
	local logKey = why or "escape"
	if DotaTime() >= (bot._pactLogAt or -999) or logKey ~= bot._pactLogKey then
		bot._pactLogAt, bot._pactLogKey = DotaTime() + 3, logKey
		if why ~= nil then
			pcall(
				print,
				string.format(
					"[SHy-CLINKZ] t=%.0f death-pact-skip why=%s hp=%.2f enemies=%d rooted=%s charges=%s",
					DotaTime(),
					why,
					Fu.GetHP(bot),
					enemiesNear,
					tostring(bot:IsRooted()),
					tostring(pactState.n)
				)
			)
		else
			pcall(
				print,
				string.format(
					"[SHy-CLINKZ] t=%.0f death-pact why=escape hp=%.2f creep=%s rooted=%s charges=%s",
					DotaTime(),
					Fu.GetHP(bot),
					creep:GetUnitName(),
					tostring(bot:IsRooted()),
					tostring(pactState.n)
				)
			)
		end
	end
	if why ~= nil then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	return BOT_ACTION_DESIRE_HIGH, creep
end
function X.ConsiderDeathPact()
	if not X.HasPactCharge() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = deathPactAbility:GetCastRange()
	local maxCreepLevel = deathPactAbility:GetSpecialValueInt("creep_level")
	local nearbyCreeps = bot:GetNearbyCreeps(castRange, true)
	-- Heal (#48, game 047 10:08: Clinkz walked home at half HP). Datafeed: Death Pact heals and adds max HP
	-- (175/250/325/400 for 45s; the current HP stays when it ends), charges 1/1/2/2. Missing 80% of the gain or under
	-- 60% HP, no enemy hero within 900: eat the biggest creep in range, in any mode, even with a pact up.
	do
		local gain = deathPactAbility:GetSpecialValueInt("health_gain")
		local missing = bot:GetMaxHealth() - bot:GetHealth()
		local enemiesNear = #(bot:GetNearbyHeroes(900, true, BOT_MODE_NONE) or {})
		if (missing >= gain * 0.8 or Fu.GetHP(bot) < 0.6) and enemiesNear == 0 then
			local creep = GetMostHPCreepLevel(nearbyCreeps, maxCreepLevel)
			if creep ~= nil and not creep:IsAncientCreep() and X.CanSpendPact("heal") then
				pcall(
					print,
					string.format(
						"[SHy-CLINKZ] t=%.0f death-pact why=heal hp=%.2f gain=%d creep=%s charges=%s",
						DotaTime(),
						Fu.GetHP(bot),
						gain,
						creep:GetUnitName(),
						tostring(pactState.n)
					)
				)
				return BOT_ACTION_DESIRE_HIGH, creep
			end
		end
	end
	if Fu.IsInLaningPhase() then
		if Fu.IsLaning(bot) then
			local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(castRange, true)
			for _, creep in pairs(nearbyLaneCreeps) do
				if
					Fu.IsValid(creep)
					and Fu.CanBeAttacked(creep)
					and (Fu.IsKeyWordUnit("ranged", creep) or Fu.IsKeyWordUnit("siege", creep))
					and creep:GetLevel() <= maxCreepLevel
				then
					local nearbyAllies = Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE)
					if
						nearbyAllies ~= nil
						and #nearbyAllies >= 1
						and GetUnitToUnitDistance(creep, nearbyAllies[1]) < 600
						and botTarget ~= creep
						and not bot:HasModifier("modifier_clinkz_death_pact")
						and X.CanSpendPact("other")
					then
						return BOT_ACTION_DESIRE_HIGH, creep
					end
				end
			end
		end
	else
		local creep = GetMostHPCreepLevel(nearbyCreeps, maxCreepLevel)
		if
			creep ~= nil
			and not bot:HasModifier("modifier_clinkz_death_pact")
			and not creep:IsAncientCreep()
			and X.CanSpendPact("other")
		then
			return BOT_ACTION_DESIRE_HIGH, creep
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderSkeletonWalk()
	if
		not skeletonWalkAbility:IsFullyCastable()
		or bot:HasModifier("modifier_clinkz_wind_walk")
		or Fu.IsRealInvisible(bot)
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local roshanLocation = Fu.GetCurrentRoshanLocation()
	local tormentorLocation = Fu.GetTormentorLocation(GetTeam())
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	-- Hunt (#94, maintainer's play; game 050 30:40: he saw Lich alone and hit him from the edge of his range).
	local okPrey, prey = pcall(X.FindPrey)
	if okPrey and prey ~= nil then
		X.LockHuntTarget(prey)
		bot._huntPrey = prey
		bot._huntLockAt = DotaTime()
		bot._huntLockFor = 30
		bot._huntRange = 3200
		pcall(
			print,
			string.format(
				"[SHy-CLINKZ] t=%.0f hunt start target=%s dist=%d hp=%.2f target-hp=%.2f",
				DotaTime(),
				(string.gsub(prey:GetUnitName(), "npc_dota_hero_", "")),
				GetUnitToUnitDistance(bot, prey),
				Fu.GetHP(bot),
				Fu.GetHP(prey)
			)
		)
		return BOT_ACTION_DESIRE_HIGH
	end
	if isGoingOnSomeone and bot:GetActiveModeDesire() > 0.65 then
		if
			Fu.IsValidTarget(botTarget)
			and GetUnitToUnitDistance(bot, botTarget) > 1600
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 1200)
			local enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), 1200)
			if alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsRetreating(bot) and bot:GetActiveModeDesire() > 0.5 then
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
			then
				local alliesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearEnemy = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				if
					alliesNearEnemy ~= nil
					and enemiesNearEnemy ~= nil
					and (#enemiesNearEnemy > #alliesNearEnemy or bot:WasRecentlyDamagedByAnyHero(1.5))
				then
					return BOT_ACTION_DESIRE_HIGH
				end
			end
		end
	end
	if Fu.IsFarming(bot) then
		if bot.farmLocation ~= nil then
			if GetUnitToLocationDistance(bot, bot.farmLocation) > 3200 then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsLaning(bot) then
		if
			Fu.GetManaAfter(skeletonWalkAbility:GetManaCost()) > 0.8
			and bot:DistanceFromFountain() > 100
			and bot:DistanceFromFountain() < 6000
			and Fu.IsInLaningPhase()
			and nearbyEnemies ~= nil
			and #nearbyEnemies == 0
		then
			local assignedLane = bot:GetAssignedLane()
			local laneFrontLocation = GetLaneFrontLocation(GetTeam(), assignedLane, 0)
			local laneFrontDistance = GetUnitToLocationDistance(bot, laneFrontLocation)
			if laneFrontDistance > 1600 then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if GetUnitToLocationDistance(bot, roshanLocation) > 4000 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if GetUnitToLocationDistance(bot, tormentorLocation) > 4000 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderSearingArrows()
	if not Fu.CanCastAbility(searingArrowsAbility) or bot:IsDisarmed() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local attackRange = bot:GetAttackRange()
	local manaCost = searingArrowsAbility:GetManaCost()
	local manaAfter = Fu.GetManaAfter(manaCost)
	local manaThreshold = Fu.GetManaThreshold(
		bot,
		manaCost,
		{ strafeAbility, deathPactAbility, burningBarrageAbility, burningArmyAbility, skeletonWalkAbility }
	)
	local isAutoCastOn = searingArrowsAbility:GetAutoCastState()
	-- Last hits with Searing Arrows (#48, maintainer): in lane, offer the arrow's bonus to the last-hit prediction while
	-- mana stays 20% above the reserve for his spells (game files: damage_bonus 20/35/50/65, mana 10). When a last
	-- hit needs it and Clinkz is on that creep, turn autocast on for the hit.
	bot._lastHitBonus = 0
	if Fu.IsLaning(bot) and manaAfter > manaThreshold + 0.2 then
		bot._lastHitBonus = searingArrowsAbility:GetSpecialValueInt("damage_bonus")
		local need = bot._lastHitNeedsBonus
		if
			need ~= nil
			and DotaTime() - need.at < 1.5
			and Fu.IsValid(need.creep)
			and botTarget == need.creep
			and Fu.IsInRange(bot, need.creep, attackRange + 100)
		then
			if not isAutoCastOn then
				searingArrowsAbility:ToggleAutoCast()
			end
			if DotaTime() >= (bot._searingLhLogAt or -999) then
				bot._searingLhLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-CLINKZ] t=%.0f searing-lasthit creep-hp=%d bonus=%d",
						DotaTime(),
						need.creep:GetHealth(),
						bot._lastHitBonus
					)
				)
			end
			return BOT_ACTION_DESIRE_NONE
		end
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, attackRange + 300)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:IsMagicImmune()
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			if manaAfter > manaThreshold + 0.1 then
				if not isAutoCastOn then
					searingArrowsAbility:ToggleAutoCast()
				end
				return BOT_ACTION_DESIRE_NONE
			end
		end
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot) then
		if
			Fu.IsValid(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, attackRange)
			and not Fu.CanKillTarget(botTarget, bot:GetAttackDamage() * 3, DAMAGE_TYPE_PHYSICAL)
			and not Fu.IsRoshan(botTarget)
			and not Fu.IsTormentor(botTarget)
		then
			if manaAfter > manaThreshold + 0.15 then
				if not isAutoCastOn then
					searingArrowsAbility:ToggleAutoCast()
				end
				return BOT_ACTION_DESIRE_NONE
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.CanBeAttacked(botTarget) and Fu.IsInRange(bot, botTarget, attackRange) then
			if manaAfter > manaThreshold + 0.15 then
				if not isAutoCastOn and Fu.IsHittingRoshan(bot) then
					searingArrowsAbility:ToggleAutoCast()
				end
				return BOT_ACTION_DESIRE_NONE
			end
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, attackRange) then
			if manaAfter > manaThreshold + 0.15 then
				if not isAutoCastOn and isAttacking then
					searingArrowsAbility:ToggleAutoCast()
				end
				return BOT_ACTION_DESIRE_NONE
			end
		end
	end
	if
		Fu.IsValidHero(botTarget)
		and Fu.CanBeAttacked(botTarget)
		and Fu.IsInRange(bot, botTarget, attackRange + 100)
		and not botTarget:IsMagicImmune()
		and manaAfter > manaThreshold
	then
		if not isAutoCastOn then
			searingArrowsAbility:ToggleAutoCast()
		end
		return BOT_ACTION_DESIRE_NONE
	end
	if isAutoCastOn then
		searingArrowsAbility:ToggleAutoCast()
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderBurningBarrage()
	if not burningBarrageAbility:IsTrained() or not burningBarrageAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- Not during Strafe (maintainer, game 048 44:30): the 2s channel wastes the Strafe attack speed. The cast time
	-- covers the case where the API doesn't show the modifier (game files: Strafe lasts "duration").
	local strafeFor = strafeAbility:GetSpecialValueFloat("duration")
	if
		bot:HasModifier("modifier_clinkz_strafe")
		or DotaTime() - (bot._strafeAt or -999) < (strafeFor > 0 and strafeFor or 3.5)
	then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- datafeed: Burning Barrage has no cast range and no "radius"; its arrows fly "range" (850), "projectile_width" (200) wide
	local castRange = Fu.GetProperCastRange(
		false,
		bot,
		math.max(burningBarrageAbility:GetCastRange(), burningBarrageAbility:GetSpecialValueInt("range"))
	)
	local projectileWidth = burningBarrageAbility:GetSpecialValueInt("projectile_width")
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange - 125)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 1200)
			local enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), 1200)
			if alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget then
				enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), projectileWidth - 75)
				-- Groups only (maintainer): a single target gets Strafe.
				if enemiesNearTarget ~= nil and #enemiesNearTarget >= 2 then
					return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(enemiesNearTarget)
				else
					return BOT_ACTION_DESIRE_HIGH, botTarget:GetExtrapolatedLocation(0.5)
				end
			end
		end
	end
	if Fu.IsFarming(bot) then
		local nearbyNeutralCreeps = bot:GetNearbyNeutralCreeps(1000)
		if
			nearbyNeutralCreeps ~= nil
			and #nearbyNeutralCreeps >= 1
			and isAttacking
			and Fu.GetManaAfter(burningBarrageAbility:GetManaCost()) * bot:GetMana()
				> skeletonWalkAbility:GetManaCost()
		then
			if Fu.IsBigCamp(nearbyNeutralCreeps) or nearbyNeutralCreeps[1]:IsAncientCreep() then
				if #nearbyNeutralCreeps >= 2 then
					return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(nearbyNeutralCreeps)
				end
			else
				if #nearbyNeutralCreeps >= 3 then
					return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(nearbyNeutralCreeps)
				end
			end
		end
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 4 then
			return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(nearbyLaneCreeps)
		end
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 4 then
			return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(nearbyLaneCreeps)
		end
	end
	if Fu.IsDoingRoshan(bot) or Fu.IsDoingTormentor(bot) then
		if
			(Fu.IsRoshan(botTarget) or Fu.IsTormentor(botTarget))
			and Fu.IsInRange(bot, botTarget, bot:GetAttackRange())
			and Fu.IsHittingRoshan(bot)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderBurningArmy()
	-- checked burningBarrageAbility by mistake; Burning Army is burningArmyAbility
	if not burningArmyAbility:IsTrained() or not burningArmyAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local attackRange = bot:GetAttackRange()
	local castRange = burningArmyAbility:GetCastRange()
	local radius = 900
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange + radius / 2, radius, 0, 0)
		local enemiesNearLocation = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		if enemiesNearLocation ~= nil and #enemiesNearLocation >= 2 then
			if GetUnitToLocationDistance(bot, Fu.GetCenterOfUnits(enemiesNearLocation)) > castRange then
				return BOT_ACTION_DESIRE_HIGH,
					Fu.Site.GetXUnitsTowardsLocation(bot, Fu.GetCenterOfUnits(enemiesNearLocation), castRange)
			else
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(enemiesNearLocation)
			end
		end
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 1200)
			local enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), 1200)
			if alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget then
				enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), radius)
				if enemiesNearTarget ~= nil and #enemiesNearTarget >= 1 then
					if GetUnitToLocationDistance(bot, Fu.GetCenterOfUnits(enemiesNearTarget)) > castRange then
						return BOT_ACTION_DESIRE_HIGH,
							Fu.Site.GetXUnitsTowardsLocation(bot, Fu.GetCenterOfUnits(enemiesNearTarget), castRange)
					else
						return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(enemiesNearTarget)
					end
				else
					if GetUnitToUnitDistance(bot, botTarget) > castRange then
						return BOT_ACTION_DESIRE_HIGH,
							Fu.Site.GetXUnitsTowardsLocation(bot, botTarget:GetLocation(), castRange)
					else
						return BOT_ACTION_DESIRE_HIGH, botTarget:GetExtrapolatedLocation(0.5)
					end
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function GetMostHPCreepLevel(creeps, maxLevel)
	local bestCreep = nil
	local bestHealth = 0
	for _, creep in pairs(creeps) do
		local health = creep:GetHealth()
		local level = creep:GetLevel()
		if health > bestHealth and level <= maxLevel and not Fu.IsKeyWordUnit("flagbearer", creep) then
			bestCreep = creep
			bestHealth = health
		end
	end
	return bestCreep
end
return X
