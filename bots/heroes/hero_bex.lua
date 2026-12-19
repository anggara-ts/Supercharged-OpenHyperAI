-- Bex & Bogg (#406, new in client 7029, 2026-12-11): skill build, item build, and ability use for this hero.
-- Game data: client 7029 scripts/npc/heroes/npc_dota_hero_bex.txt (local/game-data/2026-12-11) and the Valve datafeed
-- (https://www.dota2.com/datafeed/herodata?language=english&hero_id=150, read 2026-12-12). The decisions that need no
-- bot API are in bots/lib/systems/bex_rules.lua (tests/test_bex.lua). What the files cannot settle is marked
-- "unverified" and kept conservative; every cast decision prints a throttled [SHy-BEX] line so a game shows it.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local BexRules = require(GetScriptDirectory() .. "/lib/systems/bex_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
-- Maintainer trial (2026-12-12, #406): mid is her main role. "bex is more suitable for mid i think. 3rd skill is
-- channeling and damaging area in her direction ... it is the main damage dealer." The draft gives her pos 2 first
-- (hero_pos_weights.lua); pos 4 and 5 keep the support builds below.
local isCore = sRole == "pos_1" or sRole == "pos_2" or sRole == "pos_3"
-- Talents (Ability10-17 of the game file, two per tier): level 10 Cosmic Horrors cooldown -2 or Eldritch Grasp radius
-- +50; level 15 Cosmic Horror health +175 or The Howling Mass cooldown -15; level 20 Madness magic resistance -0.2%
-- per stack or Engorge barrier per hero; level 25 Cosmic Horror haste or Madness duration +1s. Fu.Skill.GetTalentBuild
-- takes a tier's first talent (in slot order) for { 0, 10 } and its second for { 10, 0 }. No match data for the hero
-- yet. Support: Horrors cooldown, Mass cooldown, Madness resistance, Madness duration. Mid (trial): Grasp radius at 10
-- instead (tentacle_range and latch_range +50: the Grasp-Horrors-Shriek combo catches more heroes), the rest the same
-- (the Madness magic-resistance talent feeds Shriek's magic damage).
local tTalentTreeList = { ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 0, 10 } }
if isCore then
	tTalentTreeList["t10"] = { 10, 0 }
end
-- Support: Cosmic Horrors first (root_duration 1.0 / 1.5 / 2.0 / 2.5 and impact_damage 50-125 grow, AbilityCooldown 16
-- flat), Eldritch Grasp second (AbilityCooldown 26 / 22 / 18 / 14), one point of Shriek early, the ultimate at 6 / 12 /
-- 18. Mid (trial): Shriek maxed first (damage_per_second_tooltip 50 / 100 / 150 / 200 for AbilityChannelTime 4.0, the
-- damage dealer), one point each of Cosmic Horrors (level 1) and Eldritch Grasp (level 3) for the combo, then Horrors
-- (the root grows), then Grasp.
local tAllAbilityBuildList = { { 1, 2, 1, 3, 1, 6, 1, 2, 2, 2, 6, 3, 3, 3, 6 } }
if isCore then
	tAllAbilityBuildList = { { 1, 3, 2, 3, 3, 6, 3, 1, 1, 1, 6, 2, 2, 2, 6 } }
end
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- No match data for a hero this new (Stratz / Dotabuff had none on 2026-12-12): a hand list for a support caster with
-- point spells, built like the pos 4/5 lists of Warlock and Lion. Aether Lens for the 700 range of Eldritch Grasp and
-- the 900 of Cosmic Horrors; the Scepter grants Tendril from Beyond (IsGrantedByScepter), the Shard makes Cosmic Horrors
-- split and The Howling Mass release horrors (HasShardUpgrade).
-- Armor and magic resistance count twice (maintainer, 2026-12-12): Cosmic Horrors "have
-- horror_resistance_share_percent 50% of Bex's armor and magic resistance" (bex_cosmic_horrors,
-- npc_dota_hero_bex.txt), so they make the horrors tougher too (whether item bonuses are part of the shared armor is
-- unverified). Values from items.txt (client 7029): Glimmer Cape bonus_magical_armor 20, Solar Crest bonus_armor 7,
-- Lotus Orb bonus_armor 10, Shiva's Guard bonus_armor 17. Shard and Scepter early ("shard and scepter is quite good
-- too"): the Shard (HasShardUpgrade) makes a dying horror split into two Lesser Horrors and The Howling Mass release
-- horrors; the Scepter grants Tendril from Beyond (IsGrantedByScepter). Kaya is for mid Bex only; support Bex skips it
-- (maintainer, 2026-12-13: "kaya for mid bex, support bex can skip kaya").
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 263,026 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_mantle",
	"item_magic_stick",
	"item_magic_wand",
	"item_arcane_boots",
	"item_blink",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_shivas_guard",
	"item_rod_of_atos",
	"item_glimmer_cape",
	"item_ultimate_scepter_2",
	"item_gungir",
	"item_solar_crest",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 217,921 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_mantle",
	"item_magic_stick",
	"item_magic_wand",
	"item_arcane_boots",
	"item_blink",
	"item_glimmer_cape",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_rod_of_atos",
	"item_black_king_bar",
	"item_ultimate_scepter_2",
	"item_gungir",
	"item_aether_lens",
	"item_moon_shard",
}
-- Mid (maintainer trial, 2026-12-12): a channel caster that stands still and disarmed for 4s (Shriek), built like the
-- pos 2 casters Lina and Pugna. Stratz and Dotabuff had no Bex data on 2026-12-12, so this is a hand list. Null
-- Talisman and Bottle for the lane; Arcane Boots, then Aether Lens before Kaya (maintainer, 2026-12-13: "for next, bex
-- to get aether lens before kaya"; items.txt client 7029: cast_range_bonus 200, bonus_mana 300, so Grasp 900, Horrors
-- 1100, Shriek 1300 and the combo's wait 1050 from the anchor instead of 850); Kaya for the mana of three spells in a
-- row (the combo costs 270 to 390), then Yasha and Kaya (maintainer, 2026-12-14: "bex to build kaya and yasha"); the
-- Shard right after; Blink for the mass-blink opener (X.MassBlinkCheck); the Scepter (Tendril); Black King Bar so a
-- stun does not break the Shriek; Shiva's Guard (bonus_armor 17, half of it on every horror); Boots of Travel replaces
-- Arcane before Octarine (maintainer, 2026-12-14: "replace arcane boots with boots of travel before buying octarine
-- core"); Octarine Core for the cooldowns of the three spells.
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 154,550 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_mantle",
	"item_circlet",
	"item_null_talisman",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_shivas_guard",
	"item_ultimate_scepter_2",
	"item_rod_of_atos",
	"item_octarine_core",
	"item_overwhelming_blink",
	"item_aether_lens",
	"item_moon_shard",
}
-- A safe or off lane slot (a forced test pick) gets the mid list.
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 6,868 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_shivas_guard",
	"item_ultimate_scepter_2",
	"item_witch_blade",
	"item_kaya_and_sange",
	"item_rod_of_atos",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 49,600 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_power_treads",
	"item_blink",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_shivas_guard",
	"item_ultimate_scepter_2",
	"item_rod_of_atos",
	"item_consecrated_wraps",
	"item_overwhelming_blink",
	"item_octarine_core",
	"item_gungir",
	"item_moon_shard",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_priest" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = true
-- Cosmic Horrors and the Tendril are uncontrollable (minion_lib CantBeControlled leaves them alone).
function X.MinionThink(minion)
	Minion.MinionThink(minion)
end
local cosmicHorrorsAbility = SafeAbility(bot:GetAbilityByName("bex_cosmic_horrors"), "bex_cosmic_horrors", "bex")
local eldritchGraspAbility = SafeAbility(bot:GetAbilityByName("bex_eldritch_grasp"), "bex_eldritch_grasp", "bex")
local shriekAbility = SafeAbility(bot:GetAbilityByName("bex_shriek"), "bex_shriek", "bex")
local shriekStopAbility = SafeAbility(bot:GetAbilityByName("bex_shriek_stop"), "bex_shriek_stop", "bex")
local howlingMassAbility = SafeAbility(bot:GetAbilityByName("bex_howling_mass"), "bex_howling_mass", "bex")
-- Engorge is The Howling Mass's sub-ability and Tendril comes with the Scepter: both are hidden until then
-- (Fu.CanCastAbility checks IsHidden).
local engorgeAbility = SafeAbility(bot:GetAbilityByName("bex_engorge"), "bex_engorge", "bex")
local tendrilAbility = SafeAbility(bot:GetAbilityByName("bex_tendril"), "bex_tendril", "bex")
-- Modifier names from abilities_english.txt (DOTA_Tooltip_modifier_bex_howling_mass): Bex while The Howling Mass is up.
local MASS_MODIFIER = "modifier_bex_howling_mass"
-- On an enemy: grabbed by Eldritch Grasp (DOTA_Tooltip_modifier_bex_eldritch_grasp_latch) and rooted by Cosmic Horrors
-- (DOTA_Tooltip_modifier_bex_cosmic_horrors_rooted).
local LATCH_MODIFIER = "modifier_bex_eldritch_grasp_latch"
local ROOT_MODIFIER = "modifier_bex_cosmic_horrors_rooted"
-- The Cosmic Horror units (npc_units of client 7029: npc_dota_bex_cosmic_horror, npc_dota_bex_cosmic_horror_lesser).
local HORROR_UNIT = "npc_dota_bex_cosmic_horror"
-- Cast ranges: ability:GetCastRange() already counts Aether Lens (global_overrides.lua adds the item's
-- cast_range_bonus, 200 in items.txt of client 7029), so AbilityContext's lens bonus (250) is not added on top: it
-- counted the lens twice (Grasp read 1150 instead of 900).
local cosmicHorrorsDesire, cosmicHorrorsLocation, cosmicHorrorsWhy
local eldritchGraspDesire, eldritchGraspTarget
local shriekDesire, shriekLocation, shriekWhy
local howlingMassDesire, howlingMassWhy
local tendrilDesire, tendrilLocation
local context
local hpRatio
local botTarget
local nearbyEnemies, nearbyAllies
-- Shriek channel (bot._bexShriek) and Howling Mass (bot._bexMass) state and the log throttle live on the bot: one Lua
-- state for every bot.
bot._bexLogAt = bot._bexLogAt or {}

-- [SHy-BEX] t= bex <what> ...: at most one line per key every `gap` seconds.
function X.Log(key, gap, what, ...)
	local now = DotaTime()
	if now < (bot._bexLogAt[key] or -999) then
		return
	end
	bot._bexLogAt[key] = now + gap
	local ok, text = pcall(string.format, what, ...)
	pcall(print, string.format("[SHy-BEX] t=%.0f %s %s", now, "bex", ok and text or what))
end

function X.LogHorrorsHold(reach, reachMax)
	X.Log(
		"horrors-hold",
		2,
		"horrors-hold why=far-past over=%d reach=%d max=%d",
		math.floor(reach - reachMax),
		math.floor(reach),
		math.floor(reachMax)
	)
end

local function Short(unit)
	if unit == nil then
		return "none"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- Enemy heroes a spell can hit: valid, real, visible, not spell immune (every Bex spell is SPELL_IMMUNITY_ENEMIES_NO).
local function Hittable(enemy)
	return Fu.IsValidHero(enemy) and Fu.CanCastOnNonMagicImmune(enemy) and not Fu.IsSuspiciousIllusion(enemy)
end

local function HittableHeroesNear(location, radius)
	local heroes = {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(location, radius) or {}) do
		if Hittable(enemy) then
			heroes[#heroes + 1] = enemy
		end
	end
	return heroes
end

-- The Shriek cone's length: its cast range (1100, 1300 with Aether Lens). Whether the projectiles fly the lens's
-- extra 200 is unverified: shriek-cast len= and shriek-end coneDmg= show it.
function X.ShriekLength()
	return math.max(BexRules.SHRIEK_LENGTH, shriekAbility:GetCastRange() or 0)
end

-- The item think calls this instead of SkillsComplement while the cast hold is on (bot._castHoldUntil, the Puck and
-- Ringmaster pattern): the Shriek and Mass tracking and the Shriek stop keep running inside the hold.
function X.CastHoldTick()
	X.CheckTendrilProbe()
	X.TrackShriek()
	X.TrackMass()
	X.TrackCombo()
	X.TrackLaneCombo()
	if bot._bexShriek ~= nil and bot._bexShriek.running then
		X.ConsiderShriekStop()
	end
	if bot._bexPending ~= nil then
		X.RunPending()
	elseif X.ComboWaiting() then
		-- The Grasp-first combo walks back and times Horrors and the Shriek under its own hold.
		X.RefreshContext()
		X.RunCombo()
	elseif bot._bexShriek == nil or bot._bexShriek.mass then
		X.MassTick()
	end
end

function X.SkillsComplement()
	X.TrackShriek()
	X.TrackMass()
	X.CheckGraspSelfProbe()
	X.CheckTendrilProbe()
	X.TrackCombo()
	X.TrackLaneCombo()
	-- A Shriek on its way or running: no other order (game 126: a Grasp and a Mass order in the next thinks replaced the
	-- Shriek). Fu.CanNotUseAbility is true for a real channel, so the stop is checked first (as Keeper's Illuminate End).
	if bot._bexShriek ~= nil then
		if bot._bexShriek.running then
			X.ConsiderShriekStop()
		end
		-- The radial Shriek inside The Howling Mass has no mode hold (it would stop the roll); its spell orders wait in
		-- X.MassTick (X.ShriekCastHold).
		if not bot._bexShriek.mass then
			return
		end
	end
	if bot:IsChanneling() then
		return
	end
	if bot._bexPending ~= nil then
		X.RunPending()
		return
	end
	if bot:HasModifier(MASS_MODIFIER) then
		X.MassTick()
		return
	end
	bot._bexMassCasts, bot._bexEngorge, bot._bexSteer = nil, nil, nil
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() or X.OrderLocked() then
		return
	end
	context = AbilityContext.Build(bot)
	hpRatio = context.hp
	botTarget = context.target
	nearbyEnemies = context.enemies
	nearbyAllies = context.allies
	X.UpdateGroup()
	if X.TendrilFirst() then
		return
	end
	howlingMassDesire, howlingMassWhy = X.ConsiderHowlingMass()
	if howlingMassDesire > 0 then
		X.Request("mass", nil, howlingMassWhy)
		return
	end
	if X.TickLaneCombo() then
		return
	end
	-- Engorge is a sub-ability of The Howling Mass (hidden outside it): X.MassTick.
	if X.RunCombo() then
		return
	end
	if X.ConsiderSave() then
		return
	end
	local cosmicHorrorsReach
	cosmicHorrorsDesire, cosmicHorrorsLocation, cosmicHorrorsWhy, cosmicHorrorsReach = X.ConsiderCosmicHorrors()
	if cosmicHorrorsDesire > 0 then
		-- Harass / lane-combo: refuse if no hittable hero is still in the impact (match 9142687804: heroes=0).
		-- why=farm (push / jungle) clears creeps with Horrors then Shriek (maintainer, 2026-12-14).
		local horrorsRange, horrorsRadius = X.HorrorsRangeRadius()
		local impactHeroes = #HittableHeroesNear(cosmicHorrorsLocation, horrorsRadius)
		local orderOk, orderWhy = BexRules.HorrorsOrderOk(cosmicHorrorsWhy, impactHeroes)
		if not orderOk then
			X.Log(
				"horrors-skip",
				3,
				"cosmic-horrors-skip why=%s heroes=%d refuse=%s",
				cosmicHorrorsWhy,
				impactHeroes,
				orderWhy
			)
			return
		end
		if cosmicHorrorsWhy == "chip" then
			X.Log("poke", 3, "poke why=chip spell=horrors heroes=%d", impactHeroes)
		end
		-- reach=: the target's predicted distance (beyond dist= when the circle's edge catches him past the cast range);
		-- range= and radius= as the game reads them now (Aether Lens, AoE items), max= the reach they allow
		-- (BexRules.HorrorsReachMax), over= reach - max (game 132: reach=1349 against a fixed 1300 in the check text).
		-- "group" (a team fight's densest spot) prints its distance as reach=.
		local horrorsReach = cosmicHorrorsReach or GetUnitToLocationDistance(bot, cosmicHorrorsLocation)
		local horrorsMax = BexRules.HorrorsReachMax(horrorsRange, horrorsRadius)
		X.Log(
			"horrors",
			3,
			"cosmic-horrors why=%s heroes=%d dist=%.0f reach=%.0f range=%.0f radius=%.0f max=%.0f over=%.0f%s",
			cosmicHorrorsWhy,
			impactHeroes,
			GetUnitToLocationDistance(bot, cosmicHorrorsLocation),
			horrorsReach,
			horrorsRange,
			horrorsRadius,
			horrorsMax,
			horrorsReach - horrorsMax,
			cosmicHorrorsWhy == "harass" and " solo=" .. tostring(bot._bexHarassSolo) or ""
		)
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(cosmicHorrorsAbility, cosmicHorrorsLocation)
		X.Lock(cosmicHorrorsAbility, cosmicHorrorsAbility:GetCastPoint())
		X.NoteRoot(cosmicHorrorsLocation)
		if cosmicHorrorsWhy == "lane-combo" then
			X.StartLaneCombo(cosmicHorrorsLocation)
		elseif cosmicHorrorsWhy == "farm" then
			-- Shriek follows while the glob flies (same window as harass-open).
			bot._bexHarassOpen = DotaTime() + 3
			bot._bexFarmGlobUntil = DotaTime() + 3
			X.StartFarmSpawn(cosmicHorrorsLocation)
		end
		return
	end
	eldritchGraspDesire, eldritchGraspTarget = X.ConsiderEldritchGrasp()
	if eldritchGraspDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(eldritchGraspAbility, eldritchGraspTarget)
		X.Lock(eldritchGraspAbility, 0)
		return
	end
	local tendrilWhy, tendrilHeroes, tendrilScore, tendrilTarget
	tendrilDesire, tendrilLocation, tendrilWhy, tendrilHeroes, tendrilScore, tendrilTarget = X.ConsiderTendril(false)
	if tendrilDesire > 0 then
		X.LogTendril(tendrilLocation, tendrilWhy, tendrilHeroes, tendrilScore, tendrilTarget, "-", false)
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(tendrilAbility, tendrilLocation)
		X.Lock(tendrilAbility, tendrilAbility:GetCastPoint())
		return
	end
	local shriekCreeps
	shriekDesire, shriekLocation, shriekWhy, shriekCreeps = X.ConsiderShriek()
	if shriekDesire > 0 then
		-- A Shriek at an enemy hero only with him held (X.GateShriek): rooted, stunned or disabled until it reaches him,
		-- or Cosmic Horrors first.
		local verdict, aim, root = X.GateShriek(shriekWhy, shriekLocation)
		if verdict == "root" then
			return
		end
		if verdict == "skip" then
			-- No hero Shriek: a wave or a camp alone is still fine (maintainer, 2026-12-13: "clearing creep wave without
			-- hero is fine only to use shriek").
			shriekDesire, aim, shriekWhy, shriekCreeps = X.ConsiderShriekFarm(X.ShriekLength(), true)
			if shriekDesire <= 0 then
				return
			end
			root = "-"
		end
		if shriekWhy == "chip" then
			X.Log("poke", 3, "poke why=chip spell=shriek")
		end
		X.CastShriek(aim, shriekWhy, shriekCreeps, root)
		return
	end
end

-- Cosmic Horrors' cast range and impact_radius as the game reads them now (275 when the value is missing).
function X.HorrorsRangeRadius()
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	return cosmicHorrorsAbility:GetCastRange(), radius
end

-- Cosmic Horrors (bex_cosmic_horrors): POINT | AOE, AbilityCastRange 900, AbilityCastPoint 0.3, projectile_travel_time
-- 0.75, impact_radius 275, root_duration 1.0-2.5, impact_damage 50-125 magical; a Cosmic Horror spawns for each enemy
-- hit and attacks it. The glob lands 1.05s after the order: the aim is where the target will be then, and a target past
-- the cast range is caught by the circle's edge (X.HorrorsSpot). Returns desire, location, why, reach (the target's
-- predicted distance).
function X.ConsiderCosmicHorrors()
	if not Fu.CanCastAbility(cosmicHorrorsAbility) then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local castRange = cosmicHorrorsAbility:GetCastRange()
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	local delay = cosmicHorrorsAbility:GetCastPoint() + 0.75
	if context.isTeamFight then
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, delay, 0)
		if aoe.count >= 2 then
			local horrorsRange, horrorsRadius = X.HorrorsRangeRadius()
			local reachMax = BexRules.HorrorsReachMax(horrorsRange, horrorsRadius)
			local reach = GetUnitToLocationDistance(bot, aoe.targetloc)
			if BexRules.HorrorsHold(reach, reachMax) then
				X.LogHorrorsHold(reach, reachMax)
			else
				local spot = X.ClampToRange(aoe.targetloc, reachMax)
				if #HittableHeroesNear(spot, radius) >= 2 then
					return BOT_ACTION_DESIRE_HIGH, spot, "group", reach
				end
			end
		end
	end
	if context.isEngaging and Hittable(botTarget) then
		if not Fu.IsDisabled(botTarget) or Fu.GetRemainStunTime(botTarget) < delay then
			local spot, reach = X.HorrorsSpot(botTarget)
			if spot ~= nil then
				return BOT_ACTION_DESIRE_HIGH, spot, "engage", reach
			end
		end
	end
	if context.isRetreating and bot:WasRecentlyDamagedByAnyHero(2.0) then
		for _, enemy in pairs(nearbyEnemies) do
			if Hittable(enemy) and not Fu.IsDisabled(enemy) then
				local spot, reach = X.HorrorsSpot(enemy)
				if spot ~= nil then
					return BOT_ACTION_DESIRE_HIGH, spot, "retreat", reach
				end
			end
		end
	end
	-- Poke instead of a roll (BexRules.RollGate said no): root the hero with the most heroes around him, from as far
	-- as the glob reaches, so the Shriek can follow from outside their reach.
	if X.Poking() and X.OutsideReach() then
		local best, _, spot, reach = X.BestRootTarget(radius)
		if best ~= nil then
			return BOT_ACTION_DESIRE_HIGH, spot, "chip", reach
		end
	end
	-- The lane combo (maintainer lane plan, 2026-12-13): the glob at the densest spot with a hero in it, the Shriek while it
	-- flies, the Grasp after (X.LaneComboSpot, X.TickLaneCombo). It goes before the single-laner harass below, which stays
	-- for a laner alone. Live positions must still put a hero in the impact (match 9142687804: plannedHeroes=1, heroesHit=0).
	if not context.isTeamFight and not context.isRetreating then
		local spot, creeps, heroes = X.LaneComboSpot(radius)
		if spot ~= nil and #HittableHeroesNear(spot, radius) >= 1 then
			bot._bexLanePlan = { spot = spot, creeps = creeps, heroes = heroes }
			return BOT_ACTION_DESIRE_HIGH, spot, "lane-combo", GetUnitToLocationDistance(bot, spot)
		end
	end
	-- Lane harass (maintainer, 2026-12-12, live game: "she's also not harassing enemy hero"; the old rule wanted 65% mana
	-- and the laner attacking something, and fired twice in 8 minutes): the root, impact_damage 50/75/100/125 (Valve
	-- datafeed, hero_id 150) and a horror that keeps hitting him (madness_on_hit), with mana to spend: 80% or more, or
	-- Grasp and Shriek still paid for after it, so the farm Shriek is not starved. Not under the enemy tower.
	if Fu.IsLaning(bot) and hpRatio >= 0.4 then
		local spend = BexRules.CanSpend({
			mana = bot:GetMana(),
			maxMana = bot:GetMaxMana(),
			cost = cosmicHorrorsAbility:GetManaCost(),
			reserve = eldritchGraspAbility:GetManaCost() + shriekAbility:GetManaCost(),
		})
		if (spend or isCore) and not X.NearEnemyTower() then
			local waited = false
			for _, enemy in pairs(nearbyEnemies) do
				if Hittable(enemy) and not Fu.IsDisabled(enemy) then
					local spot, reach = X.HorrorsSpot(enemy)
					if spot ~= nil then
						-- Core build: the glob opens a Shriek (BexRules.HarassHorrors; game 133: "cast horror more often than
						-- shriek"); the Shriek follows while it flies (X.ConsiderShriekFarm, bot._bexHarassOpen).
						local verdict, why = BexRules.HarassHorrors({
							core = isCore,
							canSpend = spend,
							learned = shriekAbility:GetLevel() > 0,
							shriekCd = shriekAbility:GetCooldownTimeRemaining(),
							mana = bot:GetMana(),
							maxMana = bot:GetMaxMana(),
							horrorsCost = cosmicHorrorsAbility:GetManaCost(),
							shriekCost = shriekAbility:GetManaCost(),
							graspCost = eldritchGraspAbility:GetManaCost(),
							dist = reach,
							shriekReach = X.ShriekLength() - 150,
						})
						-- Live hero still inside the impact (not only the predicted aim); match 9142687804 heroes=0.
						if verdict ~= nil and #HittableHeroesNear(spot, radius) >= 1 then
							bot._bexHarassSolo = verdict == "solo" and "yes" or "no"
							if verdict == "open" then
								bot._bexHarassOpen = DotaTime() + 3
							end
							return BOT_ACTION_DESIRE_MODERATE, spot, "harass", reach
						end
						waited = waited or why == "shriek-wait"
					end
				end
			end
			if waited then
				X.Log(
					"horrors-harass-skip",
					5,
					"horrors-harass-skip why=shriek-wait shriekCd=%.1f mp=%.2f",
					shriekAbility:GetCooldownTimeRemaining(),
					bot:GetMana() / math.max(1, bot:GetMaxMana())
				)
			end
		end
	end
	-- Push / jungle clear (maintainer, 2026-12-14): Cosmic Horrors into the densest creep clump, then Shriek.
	-- Cast range only (no blob stretch). Needs no hero in the impact (BexRules.HorrorsOrderOk why=farm).
	if (Fu.IsPushing(bot) or Fu.IsFarming(bot)) and not X.NearEnemyTower() then
		local canSpend = BexRules.CanSpend({
			mana = bot:GetMana(),
			maxMana = bot:GetMaxMana(),
			cost = cosmicHorrorsAbility:GetManaCost(),
			reserve = eldritchGraspAbility:GetManaCost() + shriekAbility:GetManaCost(),
		}) or Fu.IsAllowedToSpam(bot, cosmicHorrorsAbility:GetManaCost())
		if canSpend then
			local aoe = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, 0, 0)
			if BexRules.FarmHorrors({ creeps = aoe.count, canSpend = true }) then
				-- Only when the farm Shriek it opens can follow (live game 187, BexRules.FarmHorrorsBlock).
				local block = BexRules.FarmHorrorsBlock({
					withdraw = DotaTime() < (bot._farmWithdrawUntil or -1) or bot:GetActiveMode() == BOT_MODE_RETREAT,
					hp = Fu.GetHP(bot),
					heroNear = X.EnemySeenNear(BexRules.FARM_SHRIEK_HERO_DIST, BexRules.FARM_SHRIEK_SEEN),
					shriekCd = shriekAbility:GetLevel() > 0 and shriekAbility:GetCooldownTimeRemaining() or nil,
					mana = bot:GetMana(),
					horrorsCost = cosmicHorrorsAbility:GetManaCost(),
					shriekCost = shriekAbility:GetManaCost(),
				})
				-- FindAoELocation also counts non-creep units (game 202, 35:33: Templar Assassin's Psionic Traps), and a clump
				-- past the Shriek's scan walks out of it. Count the creeps the follow-up Shriek will see (X.FarmShriekCreepsNear).
				if block == nil and X.FarmShriekCreepsNear(aoe.targetloc, radius) < BexRules.FARM_HORRORS_CREEPS then
					block = "no-creeps"
				end
				if block ~= nil then
					X.Log(
						"horror-farm-skip",
						5,
						"horror-farm-skip why=%s hp=%.2f creeps=%d mode=%d",
						block,
						Fu.GetHP(bot),
						aoe.count or 0,
						bot:GetActiveMode()
					)
					return BOT_ACTION_DESIRE_NONE, nil, nil
				end
				local spot = X.ClampToRange(aoe.targetloc, castRange - BexRules.HORRORS_AIM_INSET)
				return BOT_ACTION_DESIRE_MODERATE, spot, "farm", GetUnitToLocationDistance(bot, spot)
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end

-- Where to aim Cosmic Horrors at an enemy hero: his spot 1.05s from now (Fu.GetCorrectLoc), when that predicted
-- distance is within cast range only (BexRules.HorrorsReach; maintainer 2026-12-14: no impact_radius stretch). Aim
-- clamps to castRange - HORRORS_AIM_INSET. Harass skips when the projected spot is past cast range. Returns the aim
-- and his predicted distance, or nil and the distance.
function X.HorrorsSpot(enemy)
	local castRange = cosmicHorrorsAbility:GetCastRange()
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	local predicted = Fu.GetCorrectLoc(enemy, cosmicHorrorsAbility:GetCastPoint() + 0.75)
	local dist = GetUnitToLocationDistance(bot, predicted)
	local reachMax = BexRules.HorrorsReachMax(castRange, radius)
	if BexRules.HorrorsHold(dist, reachMax) then
		X.LogHorrorsHold(dist, reachMax)
		return nil, dist
	end
	if not BexRules.HorrorsReach(dist, castRange, radius) then
		return nil, dist
	end
	return X.ClampToRange(predicted, castRange - BexRules.HORRORS_AIM_INSET), dist
end

-- Eldritch Grasp (bex_eldritch_grasp): UNIT_TARGET | AOE on an ALLIED unit or building (AbilityUnitTargetTeam
-- DOTA_UNIT_TARGET_TEAM_FRIENDLY), AbilityCastRange 700, AbilityCastPoint 0.0; enemies within tentacle_range 425-575 of
-- that ally are slowed (slow_pct 25-40) and after duration 3.0 pulled to it (pull_damage 60-150). Whether Bex can cast
-- it on herself is unverified: the first self cast is a probe (X.CheckGraspSelfProbe), and no Grasp goes out while it
-- is open, so the cooldown 1.5s later belongs to that cast.
-- skip: anchors not to ask again (the ones the game refused in this Mass, X.MassCasts). Returns desire, anchor, kind.
function X.ConsiderEldritchGrasp(inMass, skip)
	if not Fu.CanCastAbility(eldritchGraspAbility) or bot._bexGraspSelfAt ~= nil then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	-- The lane combo's Grasp comes after its Shriek (X.TickLaneCombo asks with step "grasp"), not before.
	if bot._bexLaneCombo ~= nil and bot._bexLaneCombo.step ~= "grasp" then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = eldritchGraspAbility:GetCastRange()
	local tentacleRange = eldritchGraspAbility:GetSpecialValueInt("tentacle_range")
	if tentacleRange <= 0 then
		tentacleRange = 425
	end
	-- Inside The Howling Mass every anchor counts, as in a fight: the pull brings them under the roll.
	local fighting = inMass or context.isEngaging or context.isTeamFight
	local best, bestScore, bestKind, bestHeroes = nil, 0, nil, 0
	local function consider(unit, kind)
		if skip ~= nil and skip[unit] then
			return
		end
		local heroes = HittableHeroesNear(unit:GetLocation(), tentacleRange)
		local targetIn = false
		for _, enemy in ipairs(heroes) do
			if enemy == botTarget then
				targetIn = true
			end
		end
		local score = BexRules.GraspScore({
			kind = kind,
			heroes = #heroes,
			targetIn = targetIn,
			allyHp = Fu.GetHP(unit),
			allyRetreating = kind == "hero" and Fu.IsRetreating(unit),
		})
		if score > bestScore then
			best, bestScore, bestKind, bestHeroes = unit, score, kind, #heroes
		end
	end
	-- An allied tower: enemies near it are pulled under its fire, in a fight or not.
	for _, tower in pairs(bot:GetNearbyTowers(castRange, false) or {}) do
		if Fu.IsValidBuilding(tower) then
			consider(tower, "tower")
		end
	end
	if fighting then
		for _, ally in pairs(nearbyAllies) do
			if
				ally ~= bot
				and Fu.IsValidHero(ally)
				and not ally:IsIllusion()
				and Fu.IsInRange(bot, ally, castRange)
			then
				consider(ally, "hero")
			end
		end
		if best == nil then
			for _, creep in pairs(bot:GetNearbyLaneCreeps(castRange, false) or {}) do
				if Fu.IsValid(creep) then
					consider(creep, "creep")
				end
			end
		end
		if best == nil and not bot._bexGraspSelfRefused then
			consider(bot, "self")
		end
	end
	if best ~= nil then
		X.Log(
			"grasp",
			3,
			"eldritch-grasp anchor=%s kind=%s heroes=%d score=%d why=%s",
			Short(best),
			bestKind,
			bestHeroes,
			bestScore,
			inMass and "mass" or (fighting and "fight" or "tower")
		)
		if bestKind == "self" and not bot._bexGraspSelfOk then
			bot._bexGraspSelfAt = DotaTime()
		end
		return BOT_ACTION_DESIRE_HIGH, best, bestKind
	end
	return BOT_ACTION_DESIRE_NONE, nil
end

-- The self-cast probe, every think: 1.5s after the first self cast of Eldritch Grasp, a cooldown means the game took
-- it (self casts go on without a probe); no cooldown means it was refused (or something cancelled the order), and
-- Bex stops trying. Either answer is logged once as evidence for the open question.
function X.CheckGraspSelfProbe()
	local at = bot._bexGraspSelfAt
	if at == nil or DotaTime() - at < 1.5 then
		return
	end
	bot._bexGraspSelfAt = nil
	-- Read more than 3s late (she died, no think ran: game 128, a stale grasp-self-refused at 686): no answer.
	if DotaTime() - at > 3 then
		X.Log("grasp-self", 60, "grasp-self-dropped late=%.1f", DotaTime() - at)
		return
	end
	local cooldown = eldritchGraspAbility:GetCooldownTimeRemaining()
	if cooldown > 0 then
		bot._bexGraspSelfOk = true
		X.Log("grasp-self", 60, "grasp-self-ok cd=%.1f", cooldown)
	else
		bot._bexGraspSelfRefused = true
		X.Log("grasp-self", 60, "grasp-self-refused cd=0 (1.5s after a self cast)")
	end
end

-- Shriek of Shuggoth (bex_shriek): POINT | AOE channel, AbilityChannelTime 4.0, AbilityCastRange 1100, a cone of 20
-- projectiles 80 wide at Bex and 300 at the end; damage_per_second_tooltip 50 / 100 / 150 / 200 magical. Bex is disarmed
-- while channelling. In The Howling Mass it is No Target, radial_blast_radius 550 around her.
function X.ConsiderShriek()
	if not Fu.CanCastAbility(shriekAbility) then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if bot:HasModifier(MASS_MODIFIER) then
		local radius = shriekAbility:GetSpecialValueInt("radial_blast_radius")
		if radius <= 0 then
			radius = 550
		end
		if #HittableHeroesNear(bot:GetLocation(), radius - 50) >= 1 then
			return BOT_ACTION_DESIRE_HIGH, nil, "mass"
		end
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if context.isRetreating or hpRatio < 0.45 then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	-- Not with two enemy heroes on top of her: she would stand still, disarmed, for 4s.
	if #HittableHeroesNear(bot:GetLocation(), 350) >= 2 and hpRatio < 0.7 then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	-- The densest aim (maintainer, 2026-12-12: "channeling and damaging area in her direction, so she may turn her
	-- direction to the enemy"): through the middle of the heroes the cone can hold (BexRules.ShriekAim). The aimed heroes
	-- are those 150 inside the cone's length, so a step back does not take them out at once.
	local length = X.ShriekLength()
	local origin = bot:GetLocation()
	local points, targetPoint = {}, nil
	for _, enemy in pairs(nearbyEnemies) do
		if Hittable(enemy) and Fu.IsInRange(bot, enemy, length - 150) then
			local loc = enemy:GetLocation()
			points[#points + 1] = { x = loc.x, y = loc.y }
			if enemy == botTarget then
				targetPoint = points[#points]
			end
		end
	end
	local ax, ay, bestCount = BexRules.ShriekAim(origin.x, origin.y, points, length, 30)
	if ax == nil then
		-- No hero in reach: the wave or the camp.
		return X.ConsiderShriekFarm(length)
	end
	local best = Vector(ax, ay, origin.z)
	local targetIn = targetPoint ~= nil
		and BexRules.InCone(origin.x, origin.y, ax, ay, targetPoint.x, targetPoint.y, length, nil, nil, 30)
	-- One hero only: aim at the fight target when the densest aim misses it.
	if bestCount == 1 and targetPoint ~= nil and not targetIn then
		best, targetIn = Vector(targetPoint.x, targetPoint.y, origin.z), true
	end
	if context.isTeamFight and bestCount >= 2 then
		return BOT_ACTION_DESIRE_HIGH, best, "group"
	end
	-- One hero: only the fight target, and only one that cannot walk out of the cone at once (rooted, stunned, slowed by
	-- Eldritch Grasp, or our Cosmic Horrors glob on its way to him) or is close. X.GateShriek then wants him held.
	if context.isEngaging and targetIn and Hittable(botTarget) then
		if Fu.IsDisabled(botTarget) or botTarget:HasModifier(LATCH_MODIFIER) or X.RootComing(botTarget) then
			return BOT_ACTION_DESIRE_HIGH, best, "held"
		end
		if Fu.IsInRange(bot, botTarget, 600) then
			return BOT_ACTION_DESIRE_MODERATE, best, "close"
		end
	end
	-- Poke: the rooted or densest group, only while no enemy can hit her where she stands (Shriek range 1100).
	if X.Poking() and X.OutsideReach() then
		return BOT_ACTION_DESIRE_HIGH, best, "chip"
	end
	return X.ConsiderShriekFarm(length)
end

-- Save an ally (maintainer, 2026-12-12, live game 33:00: "bex just walk past DP on top lane behind dire top t2. DP was
-- diving to kill kotl"; no spell at Death Prophet, then she died to him alone): an allied hero within SAVE_RANGE, hit
-- by a hero in the last 2s and under SAVE_HP, and the enemy hero on him (his attack target, else the nearest to him).
-- Cosmic Horrors roots the attacker (cast range 900), Eldritch Grasp goes on the ally when 2+ enemy heroes are near
-- him (the tentacles grab them), Shriek at the attacker when he is in the cone. Logs save ally= attacker= spell=. With
-- no spell to give, she keeps out of the attacker's reach: bot._yieldFrom makes the defend steps yield (defend.lua).
-- Returns true when an order went out.
local SAVE_RANGE, SAVE_HP = 1100, 0.6

-- Seconds until a unit dies to the enemy heroes within 1400 of it (the X.ToDie estimate), nil when none hits it.
function X.UnitToDie(unit)
	local incoming = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(unit:GetLocation(), 1400) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			incoming = incoming + (enemy:GetEstimatedDamageToTarget(true, unit, 3.0, DAMAGE_TYPE_ALL) or 0)
		end
	end
	return BexRules.ToDie(unit:GetHealth(), incoming)
end

-- True when a save Shriek for ally would hold her inside an enemy tower's reach at low HP (BexRules.SaveShriekTowerBlock,
-- game 186: died at 13:29 in a save Shriek 223 from the Dire bot T1 at 0.37 HP). Logs shriek-skip why=tower.
function X.SaveShriekUnderTower(ally)
	local tower, towerDist = nil, math.huge
	for _, unit in pairs(bot:GetNearbyTowers(1100, true) or {}) do
		if Fu.IsValidBuilding(unit) then
			local dist = GetUnitToUnitDistance(bot, unit)
			if dist < towerDist then
				tower, towerDist = unit, dist
			end
		end
	end
	if tower == nil then
		return false
	end
	local towerRange = tower:GetAttackRange()
	local allyToDie, selfToDie = X.UnitToDie(ally), X.ToDie()
	local why = BexRules.SaveShriekTowerBlock({
		towerDist = towerDist,
		towerRange = towerRange,
		hp = Fu.GetHP(bot),
		allyToDie = allyToDie,
		selfToDie = selfToDie,
	})
	if why == nil then
		return false
	end
	X.Log(
		"shriek-skip-tower",
		3,
		"shriek-skip why=%s kind=save ally=%s dist=%.0f range=%.0f hp=%.2f allyToDie=%.1f toDie=%.1f",
		why,
		Short(ally),
		towerDist,
		towerRange,
		Fu.GetHP(bot),
		allyToDie or -1,
		selfToDie or -1
	)
	return true
end
function X.ConsiderSave()
	if context.isRetreating then
		return false
	end
	local now = DotaTime()
	local ally, attacker = nil, nil
	for _, unit in pairs(nearbyAllies) do
		if
			unit ~= bot
			and Fu.IsValidHero(unit)
			and not unit:IsIllusion()
			and Fu.IsInRange(bot, unit, SAVE_RANGE)
			and Fu.GetHP(unit) < SAVE_HP
			and unit:WasRecentlyDamagedByAnyHero(2.0)
		then
			local best, bestDist = nil, math.huge
			for _, enemy in pairs(Fu.GetEnemiesNearLoc(unit:GetLocation(), 900) or {}) do
				if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
					local dist = GetUnitToUnitDistance(enemy, unit)
					if enemy:GetAttackTarget() == unit then
						dist = 0
					end
					if dist < bestDist then
						best, bestDist = enemy, dist
					end
				end
			end
			if best ~= nil and (ally == nil or Fu.GetHP(unit) < Fu.GetHP(ally)) then
				ally, attacker = unit, best
			end
		end
	end
	if ally == nil then
		return false
	end
	local function logSave(spell)
		X.Log(
			"save",
			2,
			"save ally=%s attacker=%s spell=%s allyHp=%.2f",
			Short(ally),
			Short(attacker),
			spell,
			Fu.GetHP(ally)
		)
	end
	if Hittable(attacker) then
		if Fu.CanCastAbility(cosmicHorrorsAbility) then
			local location = X.HorrorsSpot(attacker)
			if location ~= nil and not Fu.IsDisabled(attacker) then
				logSave("horrors")
				Fu.SetQueuePtToINT(bot, true)
				bot:ActionQueue_UseAbilityOnLocation(cosmicHorrorsAbility, location)
				X.Lock(cosmicHorrorsAbility, cosmicHorrorsAbility:GetCastPoint())
				X.NoteRoot(location)
				return true
			end
		end
		if Fu.CanCastAbility(eldritchGraspAbility) then
			local castRange = eldritchGraspAbility:GetCastRange()
			local tentacleRange = eldritchGraspAbility:GetSpecialValueInt("tentacle_range")
			if tentacleRange <= 0 then
				tentacleRange = 425
			end
			if Fu.IsInRange(bot, ally, castRange) and #HittableHeroesNear(ally:GetLocation(), tentacleRange) >= 2 then
				logSave("grasp")
				Fu.SetQueuePtToINT(bot, true)
				bot:ActionQueue_UseAbilityOnEntity(eldritchGraspAbility, ally)
				X.Lock(eldritchGraspAbility, 0)
				return true
			end
		end
		-- The Shriek only at a held attacker (X.GateShriek; game 130: 9 save Shrieks): the Horrors above, or a disable.
		if
			Fu.CanCastAbility(shriekAbility)
			and Fu.IsInRange(bot, attacker, X.ShriekLength() - 150)
			and not X.SaveShriekUnderTower(ally)
		then
			local verdict, aim, root = X.GateShriek("save", Fu.GetCorrectLoc(attacker, 0.5))
			if verdict == "cast" then
				logSave("shriek")
				X.CastShriek(aim, "save", nil, root)
				return true
			end
			if verdict == "root" then
				logSave("horrors")
				return true
			end
		end
	end
	-- Nothing to give: stay out of his reach for the next second.
	bot._yieldFrom, bot._yieldUntil = attacker, now + 1.0
	X.Log(
		"save-yield",
		3,
		"save-yield ally=%s attacker=%s dist=%.0f",
		Short(ally),
		Short(attacker),
		GetUnitToUnitDistance(bot, attacker)
	)
	return false
end

-- The enemy group she would roll at, once per think (SkillsComplement): the spot (BexRules.WeightedSpot, cores weigh
-- more), its distance, our heroes within 1200 of it, the summed HP fraction of the heroes there, whether a core there is
-- under BexRules.ROLL_CORE_HP, and the roll gate's answer (nil, "alone", "healthy").
local GROUP_AROUND = 1200

-- Madness of an enemy (the stack count of modifier_bex_madness_tracker; UNVERIFIED that the stacks are the Madness,
-- game 134 shows it in madness-read) and whether he is Mad (modifier_bex_madness_debuff). -1: the tracker is unreadable.
function X.Madness(enemy)
	local mad = enemy:HasModifier("modifier_bex_madness_debuff")
	local index = enemy:GetModifierByName("modifier_bex_madness_tracker")
	if index == nil or index < 0 then
		return -1, mad
	end
	local stacks = enemy:GetModifierStackCount(index)
	if stacks == nil or stacks < 0 then
		return -1, mad
	end
	return stacks, mad
end

-- Is this enemy turned: Mad, or near it under the pressure Bex can add (BexRules.NearMad)? Returns turned, weight
-- (1 Mad, 0.5 near), stacks. Nothing when the stacks are unreadable.
function X.MadTurned(enemy, perSecond)
	local stacks, mad = X.Madness(enemy)
	if stacks < 0 then
		return false, 0, stacks
	end
	if mad then
		return true, 1, stacks
	end
	if BexRules.NearMad(stacks, perSecond) then
		return true, 0.5, stacks
	end
	return false, 0, stacks
end

function X.MadPerSecond()
	local level = howlingMassAbility ~= nil and howlingMassAbility:GetLevel() or 0
	return BexRules.MadnessPerSecond(
		level,
		Fu.CanCastAbility(howlingMassAbility),
		shriekAbility ~= nil and Fu.CanCastAbility(shriekAbility)
	)
end

-- Once per think: the enemies within 1400 that are Mad (or near it) are not fighting for the enemy team. The retreat
-- reads bot._bexMadOut (whole heroes) so a Mad pair does not read as "outnumbered". Logs what the API gives.
function X.ScanMadness()
	local perSecond = X.MadPerSecond()
	local total = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), 1400) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local turned, weight, stacks = X.MadTurned(enemy, perSecond)
			total = total + weight
			if GetUnitToUnitDistance(bot, enemy) <= 1200 then
				X.Log(
					"madness-read-" .. Short(enemy),
					5,
					"madness-read hero=%s stacks=%d mad=%s turned=%s",
					Short(enemy),
					stacks,
					tostring(enemy:HasModifier("modifier_bex_madness_debuff")),
					tostring(turned)
				)
			end
		end
	end
	bot._bexMadOut = { at = DotaTime(), n = math.floor(total) }
end

-- The gate at a spot: every enemy hero within GROUP_AROUND of it counts for "alone", the group HP and a low core (game
-- 128, 3104: enemies=2 inside the spot where the retreat saw 5); our heroes within 1200 of it, Bex not counted.
-- spotHeroes: heroes the caller counted at the spot (the larger count wins). Returns { around, allies, hp, coreLow,
-- gate }.
function X.GateAt(spot, spotHeroes)
	local info = { around = 0, allies = 0, hp = 1, coreLow = false }
	local health, maxHealth = 0, 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(spot, GROUP_AROUND) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			info.around = info.around + 1
			health = health + enemy:GetHealth()
			maxHealth = maxHealth + enemy:GetMaxHealth()
			local okCore, core = pcall(Fu.IsCore, enemy)
			if okCore and core == true and Fu.GetHP(enemy) < BexRules.ROLL_CORE_HP then
				info.coreLow = true
			end
		end
	end
	if maxHealth > 0 then
		info.hp = health / maxHealth
	end
	for _, ally in pairs(Fu.GetAlliesNearLoc(spot, 1200) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			info.allies = info.allies + 1
		end
	end
	if info.around > 0 or (spotHeroes or 0) > 0 then
		info.gate = BexRules.RollGate({
			heroes = math.max(spotHeroes or 0, info.around),
			alliesAtGroup = info.allies,
			groupHp = info.hp,
			coreLow = info.coreLow,
		})
		-- Mad enemies (or ones the Mass turns within 2 s) fight each other: the Mass is worth it at any group HP, and
		-- "outnumbered" is not (game 133, 15:50). Reads Madness only when the Mass is ready.
		if info.gate ~= nil and howlingMassAbility ~= nil and Fu.CanCastAbility(howlingMassAbility) then
			local perSecond = X.MadPerSecond()
			local turned = 0
			for _, enemy in pairs(Fu.GetEnemiesNearLoc(spot, GROUP_AROUND) or {}) do
				if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) and X.MadTurned(enemy, perSecond) then
					turned = turned + 1
				end
			end
			local enemies = math.max(spotHeroes or 0, info.around)
			info.turned = turned
			if BexRules.MadnessOpens(turned, enemies, info.allies) then
				X.Log(
					"mass-madness",
					5,
					"howling-mass why=madness turned=%d was=%s enemies=%d allies=%d",
					turned,
					info.gate,
					enemies,
					info.allies
				)
				info.gate = nil
			end
		end
	end
	return info
end

function X.UpdateGroup()
	local points = X.EnemyPoints(BexRules.MASS_REACH + 300)
	local x, y, _, heroes, cores = BexRules.WeightedSpot(points, 300)
	local group = { heroes = 0, cores = 0, dist = math.huge, allies = 0, hp = 1, coreLow = false, around = 0 }
	bot._bexGroup = group
	if x == nil then
		return group
	end
	local spot = Vector(x, y, bot:GetLocation().z)
	group.x, group.y, group.heroes, group.cores = x, y, heroes, cores
	group.dist = GetUnitToLocationDistance(bot, spot)
	local info = X.GateAt(spot, heroes)
	group.around, group.allies, group.hp, group.coreLow, group.gate =
		info.around, info.allies, info.hp, info.coreLow, info.gate
	group.turned = info.turned
	return group
end

-- Our heroes within range of Bex (not counting her).
function X.AlliesNear(range)
	local count = 0
	for _, ally in pairs(nearbyAllies or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and Fu.IsInRange(bot, ally, range) then
			count = count + 1
		end
	end
	return count
end

-- Poke instead of rolling: an enemy group (two heroes or more) within reach that the roll gate turns down, and she
-- is not running. One hero is the lane harass or the fight rules.
function X.Poking()
	local group = bot._bexGroup
	return group ~= nil
		and group.heroes >= 2
		and group.gate ~= nil
		and X.AlliesNear(1200) >= 1
		and group.dist <= BexRules.MASS_REACH + 300
		and not context.isRetreating
		and hpRatio >= 0.4
end

-- The hittable enemy hero in the Cosmic Horrors reach (X.HorrorsSpot) with the most enemy heroes within radius of him.
-- Returns him, that count, the aim and his predicted distance.
function X.BestRootTarget(radius)
	local best, bestCount, bestSpot, bestReach = nil, 0, nil, nil
	for _, enemy in pairs(nearbyEnemies) do
		if Hittable(enemy) then
			local spot, reach = X.HorrorsSpot(enemy)
			local count = #HittableHeroesNear(enemy:GetLocation(), radius)
			if spot ~= nil and count > bestCount then
				best, bestCount, bestSpot, bestReach = enemy, count, spot, reach
			end
		end
	end
	return best, bestCount, bestSpot, bestReach
end

-- No enemy hero can hit her where she stands: each is farther than his attack range + 150 (+ 50 when rooted or
-- disabled, as he cannot walk in).
function X.OutsideReach()
	for _, enemy in pairs(nearbyEnemies) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() then
			local margin = Fu.IsDisabled(enemy) and 50 or 150
			if GetUnitToUnitDistance(bot, enemy) <= enemy:GetAttackRange() + margin then
				return false
			end
		end
	end
	return true
end

-- Within 850 of an enemy tower (attack range 700 + room): no 4s channel or lane harass there. A failed lookup counts
-- as no tower.
function X.NearEnemyTower()
	local ok, near = pcall(Fu.IsLocHaveTower, 850, true, bot:GetLocation())
	return ok and near == true
end

-- The mana a full combo needs (Grasp + Horrors + Shriek, AbilityManaCost at their levels).
function X.ComboCost()
	return eldritchGraspAbility:GetManaCost() + cosmicHorrorsAbility:GetManaCost() + shriekAbility:GetManaCost()
end

-- Shriek on a wave or a camp, or at the enemy laner (maintainer, 2026-12-12: "bex is not spammy enough to use 3rd skill
-- for farming when mana is full. she's also not harassing enemy hero"): in the laning, farm and push modes, with
-- mana to spend (BexRules.CanSpend: 80% or more, or the combo still paid for after it). The cone goes where it hits the
-- most, a hero counting as 3 creeps, so an aim through the laner and his wave wins. Not near an enemy tower.
-- creepsOnly: the cone at creeps alone (a harass Shriek the root gate turned down). Returns desire, location, why, creeps.
-- Game 195: 10 of 23 farm globs had no farm Shriek after them and no skip line. Within 3s of a farm glob, say which
-- check turned the follow-up Shriek down (mode / spend / tower / cone).
function X.FarmShriekNone(why, creeps)
	if DotaTime() < (bot._bexFarmGlobUntil or -1) then
		X.Log(
			"shriek-farm-none",
			3,
			"shriek-farm-none why=%s creeps=%d mode=%d mp=%.2f",
			why,
			creeps or 0,
			bot:GetActiveMode(),
			bot:GetMana() / math.max(1, bot:GetMaxMana())
		)
	end
end
-- Creeps the farm Shriek counts (lane creeps; neutrals too while farming; attackable, within its scan of
-- ShriekLength() - 100) that stand within radius of spot. The farm Horrors needs FARM_HORRORS_CREEPS of them.
function X.FarmShriekCreepsNear(spot, radius)
	local scan = X.ShriekLength() - 100
	local count = 0
	local function addCreeps(list)
		for _, creep in pairs(list or {}) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and GetUnitToLocationDistance(creep, spot) <= radius then
				count = count + 1
			end
		end
	end
	addCreeps(bot:GetNearbyLaneCreeps(scan, true))
	if Fu.IsFarming(bot) then
		addCreeps(bot:GetNearbyNeutralCreeps(scan))
	end
	return count
end
function X.ConsiderShriekFarm(length, creepsOnly)
	local laning, farming = Fu.IsLaning(bot), Fu.IsFarming(bot)
	if not (laning or farming or Fu.IsPushing(bot)) then
		X.FarmShriekNone("mode", 0)
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local canSpend = BexRules.CanSpend({
		mana = bot:GetMana(),
		maxMana = bot:GetMaxMana(),
		cost = shriekAbility:GetManaCost(),
		reserve = X.ComboCost(),
	})
	-- The Shriek a harass / farm glob was cast to open (BexRules.HarassHorrors "open" / why=farm): the glob took its mana already.
	if not canSpend and (bot._bexHarassOpen or 0) > DotaTime() and bot:GetMana() >= shriekAbility:GetManaCost() then
		canSpend = true
	end
	-- Push / farm: the shared spam gate (#400 PushFarmSpam) also clears with short-CD skills.
	if not canSpend and (farming or Fu.IsPushing(bot)) and Fu.IsAllowedToSpam(bot, shriekAbility:GetManaCost()) then
		canSpend = true
	end
	if not canSpend or X.NearEnemyTower() then
		X.FarmShriekNone(canSpend and "tower" or "spend", 0)
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local points = {}
	local function addCreeps(list)
		for _, creep in pairs(list or {}) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
				local loc = creep:GetLocation()
				points[#points + 1] = { x = loc.x, y = loc.y, w = 1 }
			end
		end
	end
	addCreeps(bot:GetNearbyLaneCreeps(length - 100, true))
	if farming then
		addCreeps(bot:GetNearbyNeutralCreeps(length - 100))
	end
	for _, enemy in pairs(creepsOnly and {} or nearbyEnemies) do
		if Hittable(enemy) and Fu.IsInRange(bot, enemy, length - 150) then
			local loc = enemy:GetLocation()
			points[#points + 1] = { x = loc.x, y = loc.y, w = 3, hero = true }
		end
	end
	local origin = bot:GetLocation()
	local ax, ay, _, creeps, heroes = BexRules.WeightedShriekAim(origin.x, origin.y, points, length, 30)
	local why = BexRules.ShriekFarmWhy({ canSpend = true, creeps = creeps, heroes = heroes, laning = laning })
	if why == nil and heroes > 0 then
		-- Outside the lane a hero plus a creep is no reason: the best cone of creeps alone.
		local creepPoints = {}
		for _, point in ipairs(points) do
			if not point.hero then
				creepPoints[#creepPoints + 1] = point
			end
		end
		ax, ay, _, creeps, heroes = BexRules.WeightedShriekAim(origin.x, origin.y, creepPoints, length, 30)
		why = BexRules.ShriekFarmWhy({ canSpend = true, creeps = creeps, heroes = heroes, laning = laning })
	end
	if why == nil then
		X.FarmShriekNone("cone", creeps)
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local block = BexRules.FarmShriekBlock({
		why = why,
		hp = Fu.GetHP(bot),
		heroNear = why == "farm" and X.EnemySeenNear(BexRules.FARM_SHRIEK_HERO_DIST, BexRules.FARM_SHRIEK_SEEN)
			or false,
	})
	if block ~= nil then
		X.Log("shriek-farm-skip", 5, "shriek-farm-skip why=%s hp=%.2f creeps=%d", block, Fu.GetHP(bot), creeps or 0)
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	return BOT_ACTION_DESIRE_MODERATE, Vector(ax, ay, origin.z), why, creeps
end

-- An enemy hero within dist of her now, or last seen there within the last secs seconds (GetHeroLastSeenInfo, as
-- danger_map.lua reads it). For the farm Shriek gate (BexRules.FarmShriekBlock).
function X.EnemySeenNear(dist, secs)
	local origin = bot:GetLocation()
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToUnitDistance(bot, enemy) <= dist
		then
			return true
		end
	end
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local okInfo, info = pcall(GetHeroLastSeenInfo, pid)
			local seen = okInfo and info ~= nil and info[1] or nil
			if
				seen ~= nil
				and seen.location ~= nil
				and (seen.time_since_seen or 999) <= secs
				and Fu.GetLocationToLocationDistance(origin, seen.location) <= dist
			then
				return true
			end
		end
	end
	return false
end

-- Order lock: after a spell order, no other spell order until that spell's cooldown shows or its cast point (plus
-- 0.35s) is over. Game 126, t=1493: Shriek, Eldritch Grasp and The Howling Mass were ordered in three thinks of one
-- second, each order replacing the one before.
function X.Lock(ability, castPoint)
	bot._bexLock = { ability = ability, untilAt = DotaTime() + (castPoint or 0) + 0.35 }
end

-- Inside The Howling Mass the lock lasts until the spell's cooldown starts, at most castPoint + MASS_LOCK (game 128:
-- with castPoint + 0.35 a second order went out in the same second at 1546, 2391, 2930 and 3106 - Horrors, Shriek and
-- Grasp, or Horrors and a steer move - and the first was refused; OrderLocked frees it once the cooldown shows).
local MASS_LOCK = 1.0
function X.MassLock(ability)
	bot._bexLock = { ability = ability, untilAt = DotaTime() + ability:GetCastPoint() + MASS_LOCK }
end

function X.OrderLocked()
	local lock = bot._bexLock
	if lock == nil then
		return false
	end
	if DotaTime() >= lock.untilAt or lock.ability:GetCooldownTimeRemaining() > 0 then
		bot._bexLock = nil
		return false
	end
	return true
end

-- The cast hold for Shriek and The Howling Mass (the Puck / Ringmaster pattern, hero_puck.lua, hero_ringmaster.lua).
-- Game 126: all 14 Shriek orders read never-started, and 5 Mass orders never brought the Mass up. Shriek has
-- AbilityChannelTime 4.0 but no DOTA_ABILITY_BEHAVIOR_CHANNELLED (npc_dota_hero_bex.txt), so the engine's channel
-- guards (bot:IsChanneling(), OhaCastGuard, Fu.CanNotUseAction) did not see it, and the next mode Think's move or
-- attack order ended it (the attack and retreat modes acted in the same second: [SHy-LANE] desire-zero,
-- [SHy-RETREAT] hard-retreat). The Mass has AbilityCastPoint 1.0: the retreat mode's move replaced it at t=2012.
-- Now: the order waits until the outpost mode's hold is the active mode (mode_outpost_generic.lua heroSpecificDesire
-- for Bex: no order at all while held), at most HOLD_WAIT seconds, then goes out with bot._castHoldUntil set, so the
-- item think and every wrapped mode Think wait too until the Shriek ends or the Mass is up.
local HOLD_WAIT = 0.4
-- Shriek: AbilityCastPoint 0.3 + AbilityChannelTime 4.0, and time to turn (MovementTurnRate 0.6). Mass: AbilityCastPoint
-- 1.0 and a little more.
local SHRIEK_HOLD = 0.3 + 4.0 + 0.5
local MASS_HOLD = 1.0 + 0.3

-- root: how the aimed heroes of a hero Shriek are held (X.GateShriek: rooted / stunned / disabled / coming), checked
-- again when the order goes out; nil or "-" for a Shriek that is not gated.
function X.Request(kind, location, why, creeps, root)
	local now = DotaTime()
	-- The radial Shriek inside The Howling Mass goes out at once, with no mode hold: a 4.8s hold would stop the roll.
	local inMass = kind == "shriek" and bot:HasModifier(MASS_MODIFIER)
	bot._bexPending =
		{ kind = kind, location = location, why = why, at = now, inMass = inMass, creeps = creeps, root = root }
	if not inMass then
		bot._bexHoldWantAt = now
	end
	X.RunPending()
end

-- The pending order: cast once the outpost hold is the active mode (or HOLD_WAIT is over), drop it when it is stale.
function X.RunPending()
	local pending = bot._bexPending
	if pending == nil then
		return
	end
	local now = DotaTime()
	local age = now - pending.at
	-- No order waits for a hold the retreat mode is breaking (X.RetreatBreak): it would go out without one.
	if not pending.inMass and X.RetreatBreak() then
		bot._bexPending, bot._bexHoldWantAt = nil, nil
		X.Log("hold-drop", 5, "hold-drop cause=retreat kind=%s why=%s waited=%.2f", pending.kind, pending.why, age)
		return
	end
	local held = pending.inMass or bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26)
	if age > HOLD_WAIT + 0.3 then
		bot._bexPending, bot._bexHoldWantAt = nil, nil
		X.Log("hold-drop", 5, "hold-drop cause=timeout kind=%s why=%s waited=%.2f", pending.kind, pending.why, age)
		return
	end
	if not held and age < HOLD_WAIT then
		return
	end
	local ability = pending.kind == "mass" and howlingMassAbility or shriekAbility
	if not Fu.CanCastAbility(ability) or Fu.CanNotUseAbility(bot) then
		if age >= HOLD_WAIT then
			bot._bexPending, bot._bexHoldWantAt = nil, nil
			X.Log(
				"hold-drop",
				5,
				"hold-drop cause=not-castable kind=%s why=%s waited=%.2f",
				pending.kind,
				pending.why,
				age
			)
		end
		return
	end
	bot._bexPending = nil
	if pending.kind == "mass" then
		X.FireMass(pending, held, age)
	elseif pending.root ~= nil and pending.root ~= "-" and not X.StillHeld(pending.location) then
		-- The hero aimed at is no longer held when the order would go out (the glob missed, the stun ended).
		bot._bexHoldWantAt = nil
		X.Log("shriek-skip", 3, "shriek-skip why=no-root shriek=%s at=fire waited=%.2f", pending.why, age)
	else
		X.FireShriek(pending, held, age)
	end
end

function X.FireMass(pending, held, waited)
	local now = DotaTime()
	local ctx = bot._bexMassCtx or {}
	bot._bexMassCtx = nil
	local near = #HittableHeroesNear(bot:GetLocation(), 600)
	-- heroes=: for a roll the enemy heroes at the roll spot, read again now (BexRules.RollStillOn; live game 7132d75,
	-- t=3651: why=roll heroes=0 printed the heroes within 600 of her, which a roll from 1249 away never has); for a
	-- team-fight or engage cast the heroes within 600 (near=).
	local heroes = near
	local massBlink = pending.why == "mass-blink"
	if pending.why == "roll" or massBlink then
		local group = X.UpdateGroup()
		if not BexRules.RollStillOn({ heroes = group.heroes, dist = group.dist }) then
			bot._bexHoldWantAt = nil
			X.Log(
				"hold-drop",
				5,
				"hold-drop cause=no-group kind=mass why=%s heroes=%d dist=%.0f waited=%.2f",
				pending.why,
				group.heroes,
				math.min(group.dist, 99999),
				waited
			)
			return
		end
		heroes = group.heroes
	elseif (pending.why == "engage" or pending.why == "teamfight") and near == 0 then
		-- The fight the cast was for is gone (game 138, t=2013: why=engage heroes=0 near=0, the target shadow_demon
		-- died in the 0.33s hold; she rolled after visage, 3157 away, and died at 2026).
		bot._bexHoldWantAt = nil
		X.Log("hold-drop", 5, "hold-drop cause=no-hero kind=mass why=%s near=0 waited=%.2f", pending.why, waited)
		return
	end
	X.Log(
		"mass",
		1,
		"howling-mass why=%s heroes=%d hp=%.2f held=%s waited=%.2f allies=%d around=%d gate=%s near=%d",
		pending.why,
		heroes,
		Fu.GetHP(bot),
		tostring(held),
		waited,
		ctx.allies or -1,
		ctx.around or -1,
		tostring(ctx.gate or "-"),
		near
	)
	bot._bexSteer = nil
	local okDeaths, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	bot._bexMass = {
		start = now,
		loc = bot:GetLocation(),
		why = pending.why,
		castHp = Fu.GetHP(bot),
		deaths = okDeaths and deaths or nil,
	}
	bot._castHoldUntil = now + MASS_HOLD
	bot._bexMassSample = X.SampleMassWait
	if massBlink then
		X.MassBlinkCast(bot._bexMass, ctx, now)
	end
	bot:Action_UseAbility(howlingMassAbility)
end

-- In The Howling Mass Shriek is No Target (tooltip); whether the bot API's point order still works then is unverified,
-- so the order follows the ability's behavior at the time, or the Mass modifier.
function X.FireShriek(pending, held, waited)
	local now = DotaTime()
	local location = pending.location
	local behavior = shriekAbility:GetBehavior() or 0
	local noTarget = bit.band(behavior, DOTA_ABILITY_BEHAVIOR_NO_TARGET or 4) ~= 0 or bot:HasModifier(MASS_MODIFIER)
	X.Log(
		"shriek",
		4,
		"shriek-cast why=%s creeps=%d order=%s dist=%.0f hp=%.2f mp=%.2f held=%s waited=%.2f root=%s len=%d range=%.0f",
		pending.why,
		pending.creeps or 0,
		noTarget and "no-target" or "point",
		location and GetUnitToLocationDistance(bot, location) or 0,
		Fu.GetHP(bot),
		bot:GetMana() / math.max(1, bot:GetMaxMana()),
		tostring(held),
		waited,
		pending.root or "-",
		X.ShriekLength(),
		shriekAbility:GetCastRange() or 0
	)
	-- A farm Shriek keeps going while creeps are in the cone (the empty-cone stop counts them too).
	local onCreeps = pending.why == "farm" or pending.why == "harass" or pending.why == "lane-combo"
	local okDeaths, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	bot._bexShriek = {
		start = now,
		lastHit = now,
		why = pending.why,
		mass = noTarget,
		seen = {},
		coneHp = {},
		onCreeps = onCreeps,
		startHp = Fu.GetHP(bot),
		deaths = okDeaths and deaths or nil,
		aliveAt = now,
	}
	if not noTarget then
		bot._castHoldUntil = now + SHRIEK_HOLD
	end
	if noTarget or location == nil then
		bot:Action_UseAbility(shriekAbility)
	else
		bot:Action_UseAbilityOnLocation(shriekAbility, location)
	end
end

function X.CastShriek(location, why, creeps, root)
	X.Request("shriek", location, why, creeps, root)
end

function X.ReleaseHold()
	bot._castHoldUntil, bot._bexHoldWantAt = nil, nil
end

-- The retreat mode wants her out (BexRules.RetreatBreaksHold: its desire 0.9 or more, read within 1s, not the trip to
-- complete an item): the cast hold (outpost mode 1.50) gives way for BexRules.RETREAT_BREAK_HOLD seconds, renewed
-- while the retreat stays up. Game 138: 7 of her 13 deaths show mode26/1.50 in the last 3.5s. While it is on: no hold,
-- no order waiting for one (dropped), and in The Howling Mass the steer goes home (BexRules.SteerHomeWhy "retreat").
-- Called from the outpost mode's desire (bot._bexRetreatBreak) and from X.MassTick. [SHy-BEX] hold-break once per
-- break: the retreat desire, its tag (line=), and what it ended.
-- Enemy heroes on her now: those that hit her in the last 1.5s or have her as their attack target (BexRules.MassRidesHardRetreat).
function X.HeroHitters()
	local count = 0
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and (bot:WasRecentlyDamagedByHero(enemy, 1.5) or enemy:GetAttackTarget() == bot) then
			count = count + 1
		end
	end
	return count
end

function X.RetreatBreak()
	local now = DotaTime()
	local read = {
		desire = bot._retreatDesireNow,
		line = bot._retreatLineNow,
		age = now - (bot._retreatDesireAt or -99),
		-- Own Shriek / Howling Mass self-disarm must not break the hold (#406, match 9142687804).
		mass = bot:HasModifier(MASS_MODIFIER) == true,
		shriek = bot._bexShriek ~= nil,
		hp = Fu.GetHP(bot),
	}
	-- The hard retreat in the Mass (#407 item 99, game 143): counted only when it would matter.
	read.hitters = 0
	if read.mass and BexRules.RETREAT_HARD[read.line or -1] then
		read.hitters = X.HeroHitters()
		if
			BexRules.MassRidesHardRetreat(read)
			and (read.desire or 0) >= BexRules.RETREAT_BREAK
			and now >= (bot._bexRideLogAt or -99)
		then
			bot._bexRideLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-BEX] t=%.0f bex hold-keep why=mass-hard-retreat line=%s desire=%.2f hp=%.2f hitters=%d",
					now,
					tostring(read.line),
					read.desire or 0,
					read.hp,
					read.hitters
				)
			)
		end
	end
	local breaks = BexRules.RetreatBreaksHold(read)
	if not breaks then
		return now < (bot._bexBreakUntil or -1)
	end
	local was = now < (bot._bexBreakUntil or -1)
	bot._bexBreakUntil = now + BexRules.RETREAT_BREAK_HOLD
	if was then
		return true
	end
	local pending = bot._bexPending
	if pending ~= nil and not pending.inMass then
		bot._bexPending = nil
	end
	local held = bot._castHoldUntil ~= nil and now < bot._castHoldUntil
	X.ReleaseHold()
	pcall(
		print,
		string.format(
			"[SHy-BEX] t=%.0f bex hold-break why=retreat desire=%.2f line=%s held=%s pending=%s mass=%s shriek=%s hp=%.2f hitters=%d gate=%s",
			now,
			bot._retreatDesireNow or 0,
			tostring(bot._retreatLineNow or "-"),
			tostring(held),
			pending ~= nil and pending.kind .. ":" .. tostring(pending.why) or "-",
			tostring(bot:HasModifier(MASS_MODIFIER) == true),
			bot._bexShriek ~= nil and tostring(bot._bexShriek.why) or "-",
			Fu.GetHP(bot),
			read.hitters,
			BexRules.HoldGate(read)
		)
	)
	return true
end

-- Our Cosmic Horrors glob on its way (bot._bexRoot), noted at every Horrors order outside the Mass: where it lands, when
-- (AbilityCastPoint + projectile_travel_time 0.75 after the order) and until when it roots there (root_duration 1.0 /
-- 1.5 / 2.0 / 2.5; 1.0 when the value cannot be read).
function X.NoteRoot(location)
	local now = DotaTime()
	local rootDuration = cosmicHorrorsAbility:GetSpecialValueFloat("root_duration") or 0
	if rootDuration <= 0 then
		rootDuration = 1.0
	end
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	local landAt = now + cosmicHorrorsAbility:GetCastPoint() + 0.75
	bot._bexRoot = { at = now, loc = location, landAt = landAt, untilAt = landAt + rootDuration, radius = radius }
end

-- Our glob roots this hero before a Shriek reaches him at `arrival` (default: a Shriek decided now, with the hold
-- wait) and holds him past it (BexRules.RootCovers). An order the game did not take (no cooldown 0.5s past its cast
-- point) roots nobody.
function X.RootComing(enemy, arrival)
	local root = bot._bexRoot
	if root == nil or not Fu.IsValidHero(enemy) then
		return false
	end
	local now = DotaTime()
	if
		now - root.at > cosmicHorrorsAbility:GetCastPoint() + 0.5
		and cosmicHorrorsAbility:GetCooldownTimeRemaining() <= 0
	then
		return false
	end
	if arrival == nil then
		arrival = now + BexRules.ShriekReach(GetUnitToUnitDistance(bot, enemy), HOLD_WAIT, shriekAbility:GetCastPoint())
	end
	local predicted = Fu.GetCorrectLoc(enemy, math.max(0, root.landAt - now))
	return BexRules.RootCovers({
		now = now,
		landAt = root.landAt,
		untilAt = root.untilAt,
		arrival = arrival,
		dist = Fu.GetLocationToLocationDistance(predicted, root.loc),
		radius = root.radius,
	})
end

-- How long an enemy hero stays where he is: the time left of our root (modifier_bex_cosmic_horrors_rooted) or of a stun
-- (modifier_stunned, Fu.GetRemainStunTime). Another hero's root, hex, sleep or taunt, a stun under another modifier, or
-- a time the API does not give, counts as HELD_UNKNOWN: which modifier it is is not read, so its length is unverified
-- and taken as long enough. Returns seconds, how ("rooted" / "stunned" / "disabled", nil when free).
local HELD_UNKNOWN = 9
function X.HeldFor(enemy)
	local best, how = 0, nil
	if enemy:HasModifier(ROOT_MODIFIER) then
		local left = Fu.GetModifierTime(enemy, ROOT_MODIFIER)
		best, how = left > 0 and left or HELD_UNKNOWN, "rooted"
	end
	if enemy:IsStunned() then
		local left = Fu.GetRemainStunTime(enemy)
		if left <= 0 then
			left = HELD_UNKNOWN
		end
		if left > best then
			best, how = left, "stunned"
		end
	end
	if how == nil and (enemy:IsRooted() or enemy:IsHexed() or enemy:IsNightmared() or Fu.IsTaunted(enemy)) then
		best, how = HELD_UNKNOWN, "disabled"
	end
	return best, how
end

-- Held until a Shriek `reach` seconds away reaches him: how ("rooted" / "stunned" / "disabled" / "coming": our glob on
-- its way) or nil.
function X.HeldHow(enemy, reach)
	local left, how = X.HeldFor(enemy)
	if how ~= nil and left >= reach then
		return how
	end
	if X.RootComing(enemy, DotaTime() + reach) then
		return "coming"
	end
	return nil
end

-- When the order goes out (X.RunPending): an enemy hero in the cone aimed at `location` is still held until the
-- Shriek reaches him (no hold wait left).
function X.StillHeld(location)
	if location == nil then
		return false
	end
	local origin = bot:GetLocation()
	local length = X.ShriekLength()
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(origin, length + 100) or {}) do
		if Hittable(enemy) then
			local loc = enemy:GetLocation()
			if BexRules.InCone(origin.x, origin.y, location.x, location.y, loc.x, loc.y, length, nil, nil, 30) then
				local reach = BexRules.ShriekReach(GetUnitToUnitDistance(bot, enemy), 0, shriekAbility:GetCastPoint())
				if X.HeldHow(enemy, reach) ~= nil then
					return true
				end
			end
		end
	end
	return false
end

-- The Shriek's root gate (BexRules.ShriekRootGate; maintainer, 2026-12-13: "when there is an enemy in range 900 and
-- mana is enough, do bex cast cosmic horror before shriek?"). why: the Shriek's purpose, location: its aim. A Shriek at
-- enemy heroes goes only with one of them held until it reaches him (the aim moves through the held heroes,
-- BexRules.WeightedShriekAim, held ones weighing 10); else, with Cosmic Horrors ready and the mana for it and the
-- Shriek, the Horrors go first at the aimed hero (the fight target when he is one, else the one with the most heroes
-- around), and a later think sends the Shriek while the glob flies (X.RootComing); else no hero Shriek (shriek-skip
-- why=no-root). Returns "cast" with the aim and how the heroes are held ("-" when not gated), "root", or "skip".
function X.GateShriek(why, location)
	-- Not gated: farm, mass, combo.
	if BexRules.ShriekRootGate({ why = why }) == "cast" then
		return "cast", location, "-"
	end
	local origin = bot:GetLocation()
	local length = X.ShriekLength()
	local wait = bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26) and 0 or HOLD_WAIT
	local castPoint = shriekAbility:GetCastPoint()
	local points, units = {}, {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(origin, length) or {}) do
		if Hittable(enemy) and Fu.IsInRange(bot, enemy, length - 50) then
			local loc = enemy:GetLocation()
			local reach = BexRules.ShriekReach(GetUnitToUnitDistance(bot, enemy), wait, castPoint)
			local how = X.HeldHow(enemy, reach)
			points[#points + 1] = { x = loc.x, y = loc.y, w = how and 10 or 1, hero = how ~= nil, how = how }
			units[#units + 1] = enemy
		end
	end
	local ax, ay, _, _, held = BexRules.WeightedShriekAim(origin.x, origin.y, points, length, 30)
	local heldHow = "-"
	if held > 0 then
		for _, point in ipairs(points) do
			if
				point.how ~= nil
				and heldHow == "-"
				and BexRules.InCone(origin.x, origin.y, ax, ay, point.x, point.y, length, nil, nil, 30)
			then
				heldHow = point.how
			end
		end
	end
	-- The aimed heroes (in the cone of `location`; all in reach when none is), for the Horrors.
	local aimed = {}
	for i, enemy in ipairs(units) do
		local point = points[i]
		if
			location ~= nil
			and BexRules.InCone(origin.x, origin.y, location.x, location.y, point.x, point.y, length, nil, nil, 30)
		then
			aimed[#aimed + 1] = enemy
		end
	end
	if #aimed == 0 then
		aimed = units
	end
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	local target, bestCount, spot, reach = nil, 0, nil, nil
	for _, enemy in ipairs(aimed) do
		local enemySpot, enemyReach = X.HorrorsSpot(enemy)
		if enemySpot ~= nil then
			local count = #HittableHeroesNear(enemy:GetLocation(), radius) + (enemy == botTarget and 10 or 0)
			if count > bestCount then
				target, bestCount, spot, reach = enemy, count, enemySpot, enemyReach
			end
		end
	end
	local verdict, reason = BexRules.ShriekRootGate({
		why = why,
		held = held,
		horrorsReady = Fu.CanCastAbility(cosmicHorrorsAbility),
		mana = bot:GetMana(),
		horrorsCost = cosmicHorrorsAbility:GetManaCost(),
		shriekCost = shriekAbility:GetManaCost(),
		inRange = target ~= nil,
	})
	if verdict == "cast" then
		return "cast", Vector(ax, ay, origin.z), heldHow
	end
	if verdict == "root" then
		local horrorsRange, horrorsRadius = X.HorrorsRangeRadius()
		local reachMax = BexRules.HorrorsReachMax(horrorsRange, horrorsRadius)
		if BexRules.HorrorsHold(reach, reachMax) then
			X.LogHorrorsHold(reach, reachMax)
			return "skip", nil, nil
		end
		X.Log(
			"horrors",
			3,
			"cosmic-horrors why=before-shriek shriek=%s target=%s heroes=%d dist=%.0f reach=%.0f range=%.0f radius=%.0f max=%.0f over=%.0f",
			why,
			Short(target),
			#HittableHeroesNear(spot, radius),
			GetUnitToLocationDistance(bot, spot),
			reach,
			horrorsRange,
			horrorsRadius,
			reachMax,
			reach - reachMax
		)
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(cosmicHorrorsAbility, spot)
		X.Lock(cosmicHorrorsAbility, cosmicHorrorsAbility:GetCastPoint())
		X.NoteRoot(spot)
		return "root", nil, nil
	end
	local nearest = aimed[1]
	X.Log(
		"shriek-skip",
		3,
		"shriek-skip why=no-root shriek=%s target=%s horrors=%s dist=%.0f",
		why,
		Short(nearest),
		reason or "-",
		nearest ~= nil and GetUnitToUnitDistance(bot, nearest) or -1
	)
	return "skip", nil, nil
end

-- Bex's own modifiers whose name holds "bex" (at most 4), for the probe: which modifier marks the Shriek is unknown.
function X.BexModifiers()
	local names = {}
	local count = bot:NumModifiers() or 0
	for i = 0, count - 1 do
		local name = bot:GetModifierName(i)
		if type(name) == "string" and string.find(name, "bex", 1, true) and #names < 4 then
			names[#names + 1] = name
		end
	end
	return #names > 0 and table.concat(names, ",") or "-"
end

-- HP the heroes seen in the cone lost since they were first seen there (a dead or unseen one counts 0).
function X.ConeDamage(state)
	local total = 0
	for enemy, hp in pairs(state.coneHp or {}) do
		if Fu.IsValidHero(enemy) then
			total = total + math.max(0, hp - enemy:GetHealth())
		end
	end
	return total
end

-- What the API shows of a Shriek. No CHANNELLED behavior, so bot:IsChanneling() may stay false: any of these counts as
-- on; the cooldown shows that the cast went out.
function X.ShriekSignals()
	local active = bot:GetCurrentActiveAbility()
	local signals = {
		channel = bot:IsChanneling() == true,
		ability = shriekAbility:IsChanneling() == true,
		active = active ~= nil and active:GetName() == "bex_shriek",
		stop = shriekStopAbility:GetName() == "bex_shriek_stop" and shriekStopAbility:IsHidden() == false,
		phase = shriekAbility:IsInAbilityPhase() == true,
		cd = shriekAbility:GetCooldownTimeRemaining() > 0,
	}
	signals.on = signals.channel or signals.ability or signals.active or signals.stop
	return signals
end

-- While the Shriek runs: the cone follows Bex's facing ("can turn slowly", tooltip); keep it while an enemy hero is in
-- it, stop it (bex_shriek_stop) when none is for a moment, when she is low and being hit, or when the HP she is losing
-- would kill her within a second ("dying").
function X.ConsiderShriekStop()
	local state = bot._bexShriek
	if state == nil or state.stopAt ~= nil then
		return
	end
	local now = DotaTime()
	local inMass = state.mass or bot:HasModifier(MASS_MODIFIER)
	local origin = bot:GetLocation()
	local facing = math.rad(bot:GetFacing())
	local aimX, aimY = origin.x + math.cos(facing) * 100, origin.y + math.sin(facing) * 100
	local length = X.ShriekLength()
	-- In the Mass the blast is radial (radial_blast_radius 550): game 130 read coneDmg=0 on 7 of 8 Mass Shrieks because
	-- only the facing cone was counted.
	local blast = shriekAbility:GetSpecialValueInt("radial_blast_radius")
	if blast <= 0 then
		blast = 550
	end
	local function inShriek(loc)
		if inMass then
			return Fu.GetLocationToLocationDistance(origin, loc) <= blast
		end
		return BexRules.InCone(origin.x, origin.y, aimX, aimY, loc.x, loc.y, length, nil, nil, 30)
	end
	local count = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(origin, length + 100) or {}) do
		if Hittable(enemy) then
			local loc = enemy:GetLocation()
			if inShriek(loc) then
				count = count + 1
				-- The HP each hero had when first seen in the cone: shriek-end coneDmg= is what they lost since.
				if state.coneHp[enemy] == nil then
					state.coneHp[enemy] = enemy:GetHealth()
				end
			end
		end
	end
	local creepsIn = 0
	if state.onCreeps then
		for _, creep in pairs(bot:GetNearbyCreeps(length + 100, true) or {}) do
			if Fu.IsValid(creep) then
				local loc = creep:GetLocation()
				if inShriek(loc) then
					creepsIn = creepsIn + 1
				end
			end
		end
	end
	if count > 0 or creepsIn > 0 then
		state.lastHit = now
	end
	state.maxHeroes = math.max(state.maxHeroes or 0, count)
	-- The HP loss per second over the last half second or more (one sample kept on the state).
	local hp = Fu.GetHP(bot)
	local sample = state.hpSample
	if sample == nil then
		state.hpSample = { at = now, hp = hp }
	elseif now - sample.at >= 0.5 then
		state.hpLossPerSec = math.max(0, (sample.hp - hp) / (now - sample.at))
		state.hpSample = { at = now, hp = hp }
	end
	local stop, why = BexRules.ShriekStop({
		emptyFor = now - state.lastHit,
		hp = hp,
		hurtByHero = bot:WasRecentlyDamagedByAnyHero(1.0),
		inMass = inMass,
		hpLossPerSec = state.hpLossPerSec or 0,
	})
	if not stop then
		-- A farm Shriek stops when a fight finds her (game 185 8:49-8:55, BexRules.FarmShriekStop).
		-- Close: within the longer of her attack range and the enemy hero's, plus FARM_STOP_HERO_PAD.
		local heroClose = false
		local myRange = bot:GetAttackRange()
		for _, enemy in pairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
			if
				Fu.IsValidHero(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
				and GetUnitToUnitDistance(bot, enemy)
					<= math.max(myRange, enemy:GetAttackRange()) + BexRules.FARM_STOP_HERO_PAD
			then
				heroClose = true
				break
			end
		end
		stop, why = BexRules.FarmShriekStop({
			why = state.why,
			inMass = inMass,
			heroClose = heroClose,
			hurtByHero = bot:WasRecentlyDamagedByAnyHero(1.0),
			hp = hp,
			startHp = state.startHp,
		})
	end
	if not stop then
		return
	end
	if not Fu.CanCastAbility(shriekStopAbility) then
		-- phase=cast in the Shriek's first second, when Shriek Stop may not show yet (game 128); phase=channel after it.
		local age = now - state.start
		X.Log(
			"shriek-stop-na",
			20,
			"shriek-stop unavailable why=%s phase=%s secs=%.1f",
			why,
			age < 1.0 and "cast" or "channel",
			age
		)
		-- Seen only by its cooldown: nothing shows whether the Shriek still runs, so stop holding her for it.
		if not state.seenOn then
			state.forceEnd = "stop-unavailable"
		end
		return
	end
	-- Only a Shriek the API shows running, past its cast point (game 128: a Stop judged before the channel existed).
	if not state.seenOn or now - state.start < 0.4 then
		return
	end
	state.stopWhy, state.stopAt = why, now
	bot:Action_UseAbility(shriekStopAbility)
end

-- A death since the Shriek order: her death count went up; only when it cannot be read, no think for 3s or more (as
-- X.DiedSince; a long stun would read as a death there).
function X.ShriekDied(state)
	local okDeaths, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	if okDeaths and deaths ~= nil and state.deaths ~= nil then
		return deaths > state.deaths
	end
	return state.aliveAt ~= nil and DotaTime() - state.aliveAt >= 3
end

-- The Shriek from the order to its end. started: the cooldown or an "on" signal showed. A one-time probe line 0.6s in
-- names the signals the API gives (shriek-probe), so the next game shows which one tracks the channel. The end: no
-- "on" signal any more (after one was seen), or, when only the cooldown showed, the 4.0s channel time is over.
-- shriek-end how=never-started: 1.2s after the order nothing showed (refused, or cut in the cast point).
function X.TrackShriek()
	local state = bot._bexShriek
	if state == nil then
		return
	end
	local now = DotaTime()
	local age = now - state.start
	-- She died while it ran: no think of hers runs while she is dead, so this comes at the respawn. Ended as how=died,
	-- stamped with her last think alive (game 138: shriek-end secs=104.2 how=timeout printed at the respawn, t=3058,
	-- after the death at 2958).
	if X.ShriekDied(state) then
		bot._bexShriek = nil
		X.ReleaseHold()
		pcall(
			print,
			string.format(
				"[SHy-BEX] t=%.0f bex shriek-end secs=%.1f heroesMax=%d how=died why=%s respawned=%.0f massOn=false",
				state.aliveAt,
				state.aliveAt - state.start,
				state.maxHeroes or 0,
				state.why,
				now
			)
		)
		return
	end
	state.aliveAt = now
	local signals = X.ShriekSignals()
	for _, key in ipairs({ "channel", "ability", "active", "stop", "cd" }) do
		if signals[key] then
			state.seen[key] = true
		end
	end
	if signals.on then
		state.seenOn = true
	end
	if signals.cd and state.wentOffAt == nil then
		state.wentOffAt = now
	end
	if bot:IsStunned() or bot:IsSilenced() or bot:IsHexed() then
		state.disabled = true
	end
	state.started = state.seenOn or state.wentOffAt ~= nil
	if not state.probed and age >= 0.6 then
		state.probed = true
		X.Log(
			"shriek-probe",
			30,
			"shriek-probe secs=%.1f channel=%s ability=%s active=%s stop=%s cd=%s phase=%s mode=%d anim=%s mods=%s",
			age,
			tostring(signals.channel),
			tostring(signals.ability),
			tostring(signals.active),
			tostring(signals.stop),
			tostring(signals.cd),
			tostring(signals.phase),
			bot:GetActiveMode(),
			tostring(bot:GetAnimActivity()),
			X.BexModifiers()
		)
	end
	local how = nil
	if state.forceEnd ~= nil then
		how = state.forceEnd
	elseif age > SHRIEK_HOLD + 0.5 then
		-- An upper bound: a signal that stays on must not hold every other spell for good.
		how = "timeout"
	elseif not state.started then
		if age >= 1.2 and not signals.phase then
			how = "never-started"
		end
	elseif state.seenOn then
		if not signals.on and not signals.phase then
			how = state.stopWhy or "ended"
		end
	elseif now - (state.wentOffAt or now) >= 4.0 or state.stopAt ~= nil and now - state.stopAt >= 0.2 then
		how = state.stopWhy or "ended-timer"
	end
	state.running = state.started and how == nil
	if how == nil then
		return
	end
	bot._bexShriek = nil
	X.ReleaseHold()
	local combo = bot._bexCombo
	if combo ~= nil and state.why == "combo" then
		combo.shriekHits = state.maxHeroes or 0
		combo.shriekDone = true
	end
	local seen = {}
	for key in pairs(state.seen) do
		seen[#seen + 1] = key
	end
	table.sort(seen)
	if how == "never-started" then
		X.Log(
			"shriek-end",
			1,
			"shriek-end secs=0 how=never-started why=%s mode=%d disabled=%s",
			state.why,
			bot:GetActiveMode(),
			tostring(state.disabled == true)
		)
		return
	end
	-- cutBy=: our last order while it ran (X.NoteShriekOrder), "-" when none; disabled=: stunned, silenced or hexed
	-- meanwhile; massOn=: The Howling Mass still up at the end (live game on 38657b6, t=896 and 1780: the Mass ending
	-- ended its Shriek with it).
	X.Log(
		"shriek-end",
		1,
		"shriek-end secs=%.1f heroesMax=%d how=%s why=%s seen=%s coneDmg=%d anim=%s cutBy=%s disabled=%s massOn=%s",
		age,
		state.maxHeroes or 0,
		how,
		state.why,
		#seen > 0 and table.concat(seen, ",") or "-",
		X.ConeDamage(state),
		tostring(bot:GetAnimActivity()),
		state.lastOrder or "-",
		tostring(state.disabled == true),
		tostring(bot:HasModifier(MASS_MODIFIER) == true)
	)
end

-- Our last order while a Shriek runs, for shriek-end cutBy= (live game on 38657b6: a Grasp or a Horrors order in the
-- Mass, then the Shriek ended early).
function X.NoteShriekOrder(name)
	if bot._bexShriek ~= nil then
		bot._bexShriek.lastOrder = name
	end
end

-- Inside The Howling Mass while her Shriek is ordered or runs: no Horrors, Grasp, Engorge or Tendril order, except when
-- she is in danger (BexRules.ShriekCastHold). In danger X.ConsiderShriekStop usually orders Shriek Stop first (from 0.4s
-- into the Shriek), and the hold stays on until it ends; the spells go out at once only when no Stop could be ordered.
-- Items are not held (Black King Bar, X.MassBkb), nor the steer's moves.
-- Logs mass-cast-hold spell=<the castable ones> why= left=<channel seconds left> at most every 2s, and mass-cast-free
-- why=dying|low-hp when the danger lets them through. Returns true while held.
function X.ShriekCastHold()
	local state = bot._bexShriek
	local pending = bot._bexPending
	if state == nil and (pending == nil or pending.kind ~= "shriek") then
		return false
	end
	local hp = Fu.GetHP(bot)
	local hold, why = BexRules.ShriekCastHold({
		shrieking = true,
		stopping = state ~= nil and state.stopAt ~= nil,
		hp = hp,
		hurtByHero = bot:WasRecentlyDamagedByAnyHero(1.0),
		hpLossPerSec = state ~= nil and state.hpLossPerSec or 0,
	})
	if not hold then
		X.Log("mass-cast-free", 2, "mass-cast-free why=%s hp=%.2f", why, hp)
		return false
	end
	local spells = {}
	if Fu.CanCastAbility(cosmicHorrorsAbility) then
		spells[#spells + 1] = "horrors"
	end
	if Fu.CanCastAbility(eldritchGraspAbility) then
		spells[#spells + 1] = "grasp"
	end
	if Fu.CanCastAbility(engorgeAbility) then
		spells[#spells + 1] = "engorge"
	end
	if Fu.CanCastAbility(tendrilAbility) then
		spells[#spells + 1] = "tendril"
	end
	if #spells > 0 then
		local now = DotaTime()
		-- AbilityCastPoint 0.3 + AbilityChannelTime 4.0 from the order.
		local left = state ~= nil and math.max(0, (state.start or now) + 4.3 - now) or 4.3
		X.Log("mass-cast-hold", 2, "mass-cast-hold spell=%s why=%s left=%.1f", table.concat(spells, ","), why, left)
	end
	return true
end

-- The Howling Mass (bex_howling_mass): NO_TARGET ultimate, AbilityCastPoint 1.0, barrier shield_base 600-1800,
-- duration 12-14, damage_radius 250. Rules in BexRules.HowlingMass.
function X.ConsiderHowlingMass()
	X.ScanMadness()
	if not Fu.CanCastAbility(howlingMassAbility) or bot:HasModifier(MASS_MODIFIER) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local heroesNear = #HittableHeroesNear(bot:GetLocation(), 600)
	local alliesNear = 0
	for _, ally in pairs(nearbyAllies) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and Fu.IsInRange(bot, ally, 1200) then
			alliesNear = alliesNear + 1
		end
	end
	-- The best group to roll at within reach (cores weigh more), for the cast from outside the fight (X.UpdateGroup).
	local group = bot._bexGroup or X.UpdateGroup()
	local hardRetreat = DotaTime() < (bot._hardRetreatUntil or -1)
	-- The mass-blink opener first (X.MassBlinkCheck); the rules below when it does not apply.
	local blinkOk, blinkWhy, blinkAllies = X.MassBlinkCheck(group, hardRetreat)
	if blinkOk then
		bot._bexMassCtx = {
			allies = blinkAllies,
			around = math.max(group.heroes, group.around or 0),
			gate = group.gate or "ok",
			blinkWhy = blinkWhy,
		}
		return BOT_ACTION_DESIRE_HIGH, "mass-blink"
	end
	local here = X.GateAt(bot:GetLocation(), heroesNear)
	local cast, why, skip = BexRules.HowlingMass({
		hardRetreat = hardRetreat,
		hereGate = here.gate,
		groupAround = group.around,
		heroesNear = heroesNear,
		alliesNear = alliesNear,
		hp = hpRatio,
		teamFight = context.isTeamFight,
		engaging = context.isEngaging,
		targetNear = Hittable(botTarget) and Fu.IsInRange(bot, botTarget, 400),
		retreating = context.isRetreating,
		clusterHeroes = group.heroes,
		clusterCores = group.cores,
		clusterDist = group.dist,
		alliesAtGroup = group.allies,
		groupHp = group.hp,
		coreLow = group.coreLow,
		turned = group.turned,
	})
	if cast then
		local roll = why == "roll"
		bot._bexMassCtx = {
			allies = roll and group.allies or here.allies,
			around = roll and math.max(group.heroes, group.around) or here.around,
			gate = (roll and group.gate or here.gate) or "ok",
		}
		return BOT_ACTION_DESIRE_HIGH, why
	end
	if skip ~= nil then
		X.Log(
			"mass-skip",
			10,
			"howling-mass-skip why=%s enemiesHp=%.2f allies=%d enemies=%d coreLow=%s dist=%.0f",
			skip,
			group.hp,
			group.allies,
			math.max(group.heroes, group.around or 0),
			tostring(group.coreLow),
			group.dist
		)
	end
	return BOT_ACTION_DESIRE_NONE, nil
end

-- Enemy heroes Bex can hit within `range` as weighted points: a core (pos 1-3 by Fu.IsCore) weighs
-- BexRules.MASS_CORE_WEIGHT. Fu.IsCore reads the team roles; an answer it cannot give counts as a support.
function X.EnemyPoints(range)
	local points = {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), range) or {}) do
		if Hittable(enemy) then
			local okCore, core = pcall(Fu.IsCore, enemy)
			core = okCore and core == true
			local loc = enemy:GetLocation()
			points[#points + 1] = {
				x = loc.x,
				y = loc.y,
				w = core and BexRules.MASS_CORE_WEIGHT or 1,
				core = core,
				unit = enemy,
			}
		end
	end
	return points
end

-- Inside The Howling Mass, every think (from SkillsComplement, or CastHoldTick while the hold is on): Engorge, the
-- radial Shriek, then roll at the best enemy group (maintainer, 2026-12-12: "roll towards group of enemies as much as
-- possible, prioritizing enemy cores"), or home when the barrier is gone and she is hit. While there is a group to roll
-- at, the mode hold stays on (the outpost hold, 0.6s at a time), so only these move orders steer her. Game 126 showed
-- the Mass moves (moved=943 and 2181); howling-mass-steer shows whether these orders steer it.
function X.MassTick()
	if not bot:HasModifier(MASS_MODIFIER) then
		return
	end
	-- Silenced or rooted in the Mass: Black King Bar first (the item think is held off, X.MassBkb).
	if X.MassBkb() then
		return
	end
	-- The mass-blink opener: no other order until its blink is out and measured.
	if X.MassBlinkTick() then
		return
	end
	X.TrackEngorge()
	local casts = X.MassRefusals()
	if X.OrderLocked() then
		return
	end
	local now = DotaTime()
	-- Swallowed heroes are invulnerable for engorge_duration: no Shriek, Horrors or Grasp at them until the ejection.
	local swallowing = X.Swallowing()
	-- The Shriek first, while the enemies are hittable (Engorge would hide them for 2s).
	if not swallowing and bot._bexShriek == nil and bot._bexPending == nil and Fu.CanCastAbility(shriekAbility) then
		local radius = shriekAbility:GetSpecialValueInt("radial_blast_radius")
		if radius <= 0 then
			radius = 550
		end
		-- Not when the stop rule would cut it at once (game 128, 1045 and 1357: started at 0.25 HP, stopped as low-hp).
		local stopNow = BexRules.ShriekStop({
			emptyFor = 0,
			hp = Fu.GetHP(bot),
			hurtByHero = bot:WasRecentlyDamagedByAnyHero(1.0),
			inMass = true,
		})
		if not stopNow and #HittableHeroesNear(bot:GetLocation(), radius - 50) >= 1 then
			X.EngorgeAfter("shriek")
			X.MassLock(shriekAbility)
			X.Request("shriek", nil, "mass")
			return
		end
	end
	-- The Mass Shriek is channelled: a spell order cuts it, the steer's moves do not (X.ShriekCastHold). No Engorge while
	-- a spell order waits for its cooldown (game 129, 1292-1293: Grasp, then Engorge a second later).
	if not swallowing and not X.ShriekCastHold() and next(casts.sent) == nil then
		local engorge, engorgeWhyNow, engorgeGoal, engorgeDir, engorgeHeroes = X.ConsiderEngorge()
		if engorge > 0 then
			X.Log(
				"engorge",
				3,
				"engorge why=%s heroes=%d towerDist=%.0f cdShriek=%.1f cdHorrors=%.1f cdGrasp=%.1f",
				engorgeWhyNow,
				engorgeHeroes,
				engorgeDir == "tower" and GetUnitToLocationDistance(bot, engorgeGoal) or -1,
				shriekAbility:GetCooldownTimeRemaining(),
				cosmicHorrorsAbility:GetCooldownTimeRemaining(),
				eldritchGraspAbility:GetCooldownTimeRemaining()
			)
			bot._bexEngorge = {
				at = now,
				why = engorgeWhyNow,
				goal = engorgeGoal,
				dir = engorgeDir or "none",
				heroes = engorgeHeroes,
			}
			X.NoteShriekOrder("engorge")
			bot:Action_UseAbility(engorgeAbility)
			X.MassLock(engorgeAbility)
			return
		end
		if X.MassCasts() then
			return
		end
	end
	-- The steer (BexRules.MassSteer): one target for the roll, kept until it dies or leaves vision, a clearly better
	-- group shows up, or her HP sends her home. The groups look at the same reach as the cast (game 129, 1916: cast,
	-- then steered at 3 heroes 2066 away).
	local hp, hurt = Fu.GetHP(bot), bot:WasRecentlyDamagedByAnyHero(1.5)
	local mass = bot._bexMass
	-- Home (BexRules.SteerHomeWhy): under STEER_HOME_HP (0.35), or barrier gone while hit under that threshold, or the
	-- retreat mode wants her out. Not barrierGone alone while healthy (match 9142687804: Engorge talent +350 barrier).
	local retreat = X.RetreatBreak()
	local own = { hp = hp, hurt = hurt, barrierGone = mass ~= nil and mass.barrierGone == true, retreat = retreat }
	local state = bot._bexSteer
	local why, groups = nil, nil
	if swallowing then
		-- Heroes swallowed are inside her (and invisible to the API, game 128): the kept target is frozen, and she rolls
		-- to the tower or our heroes (the ejection cone goes the way the Mass moves), or home on her own state.
		local homeWhy = BexRules.SteerHomeWhy(own)
		if (state == nil or state.target ~= "fountain") and homeWhy ~= nil then
			state, why = { target = "fountain", picked = true, since = now, home = homeWhy }, "home"
		end
	else
		-- The gate at every group, every think: each pick needs one of ours near it (game 138, t=2014-2026).
		groups = X.SteerGroups(true)
		own.now, own.groups = now, groups
		state, why = BexRules.MassSteer(state, own)
	end
	local old = bot._bexSteer
	bot._bexSteer = state
	local group = nil
	local target
	if swallowing and bot._bexEngorge.goal ~= nil then
		-- The 2s of the swallow go to the Engorge goal (our tower or our heroes) even when the steer is home: the
		-- swallowed heroes cannot hit her, and the ejection lands where the Mass rolls. Game 130: t=2539 an Engorge
		-- why=tower at towerDist=188 with the steer on the fountain was ejected at towerDist=815 (also 2379, 3556).
		local engorge = bot._bexEngorge
		target = engorge.goal
		if state ~= nil and state.target == "fountain" and not engorge.overHome then
			engorge.overHome = true
			X.Log(
				"engorge-steer",
				1,
				"engorge-steer goal=%s over=home dist=%.0f hp=%.2f",
				engorge.dir,
				GetUnitToLocationDistance(bot, engorge.goal),
				hp
			)
		end
	elseif state ~= nil and state.target == "fountain" then
		target = Fu.GetTeamFountain()
	elseif swallowing then
		target = nil
	elseif state ~= nil and state.target ~= nil then
		for _, candidate in ipairs(groups) do
			if candidate.id == state.target then
				group = candidate
			end
		end
		if group ~= nil then
			target = Vector(group.x, group.y, bot:GetLocation().z)
		end
	end
	if why ~= nil then
		X.Log(
			"mass-steer",
			0.5,
			"howling-mass-steer target=%s cores=%d heroes=%d dist=%.0f hp=%.2f gate=%s kept=%.1f why=%s hurt=%s home=%s barrier=%s",
			state.target == "fountain" and "fountain" or (group ~= nil and Short(group.id) or "none"),
			group ~= nil and group.cores or 0,
			group ~= nil and group.heroes or 0,
			target ~= nil and GetUnitToLocationDistance(bot, target) or -1,
			hp,
			tostring(group ~= nil and group.gate or "-"),
			old ~= nil and old.since ~= nil and now - old.since or 0,
			why,
			tostring(hurt),
			tostring(state.home or "-"),
			own.barrierGone and "gone" or "up"
		)
	end
	if target == nil then
		return
	end
	-- The retreat mode drives her while it breaks the hold (X.RetreatBreak): the moves home go on, the hold does not.
	if retreat then
		bot._castHoldUntil, bot._bexHoldWantAt = nil, nil
	else
		bot._castHoldUntil, bot._bexHoldWantAt = now + 0.6, now
	end
	if now >= (bot._bexSteerAt or -1) then
		bot._bexSteerAt = now + 0.25
		bot:Action_MoveToLocation(target)
	end
end

-- The steer groups for BexRules.MassSteer: one per hittable enemy hero within MASS_REACH + 300, with the enemy heroes
-- within 300 of him (their middle is where she rolls), the cores among them, whether one is under ROLL_CORE_HP, his
-- distance, and, with withGate, the roll gate there (X.GateAt; X.MassTick asks it every think: each pick needs one of
-- ours near the group, game 138).
function X.SteerGroups(withGate)
	local points = X.EnemyPoints(BexRules.MASS_REACH + 300)
	local groups = {}
	for _, point in ipairs(points) do
		local group = { id = point.unit, heroes = 0, cores = 0, lowCore = false, x = 0, y = 0 }
		for _, other in ipairs(points) do
			local dx, dy = other.x - point.x, other.y - point.y
			if dx * dx + dy * dy <= 300 * 300 then
				group.heroes = group.heroes + 1
				group.x, group.y = group.x + other.x, group.y + other.y
				if other.core then
					group.cores = group.cores + 1
					if Fu.GetHP(other.unit) < BexRules.ROLL_CORE_HP then
						group.lowCore = true
					end
				end
			end
		end
		group.x, group.y = group.x / group.heroes, group.y / group.heroes
		group.dist = GetUnitToUnitDistance(bot, point.unit)
		if withGate then
			group.gate = X.GateAt(Vector(group.x, group.y, bot:GetLocation().z), group.heroes).gate
		end
		groups[#groups + 1] = group
	end
	return groups
end

-- Cosmic Horrors and Eldritch Grasp while she rolls (maintainer, 2026-12-12, live game: "bex can cast another skills
-- when rolling. she did use ulti and killed viper around minute 8 but seems to not using any of 1st/2nd skill"; t=505-521:
-- 15.5s of Mass, no Horrors or Grasp, HP 1.00 to 0.31). Between steer orders, one at a time (X.Lock): the root on the
-- enemy hero with the most heroes around him in cast range (it keeps them under the Mass), the Grasp on an allied anchor
-- near the enemies (X.ConsiderEldritchGrasp in its fight form). The hold is renewed over the cast point, and the steer
-- goes on when the lock ends. Whether the game takes a spell order during the Mass is unverified: no cooldown
-- castPoint + 0.5s after the order logs mass-cast-refused spell= once, and that spell is not tried again in this Mass.
-- Returns true when an order went out.
-- The spell orders of this Mass: sent (waiting for the cooldown), refused ({at, n}), list (taken).
function X.MassCastState()
	local casts = bot._bexMassCasts
	if casts == nil then
		casts = { refused = {}, sent = {}, list = {} }
		bot._bexMassCasts = casts
	end
	return casts
end

-- Every think of the Mass (MassTick, before the lock): an order with no cooldown castPoint + MASS_LOCK after it was
-- refused (game 129: read 3.3s late when MassCasts did not run). A refused unit Grasp falls back to a self anchor
-- (game 129: 1 of 4 Grasps on another unit taken, 3 of 3 on herself). The refused anchor is not asked again in this
-- Mass (game 132, t=2408-2410: the retry picked tower2_mid again and was refused twice; the same tower was taken in
-- the Masses at 2681 and 3055, so the refusal is not about towers). The line names the anchor, its distance at the
-- order and now, and the active mode at the order and now, to tell a range or mode cause from a target rule.
function X.MassRefusals()
	local now = DotaTime()
	local casts = X.MassCastState()
	for name, sent in pairs(casts.sent) do
		if now - sent.at >= sent.ability:GetCastPoint() + MASS_LOCK then
			casts.sent[name] = nil
			if sent.ability:GetCooldownTimeRemaining() > 0 then
				casts.list[#casts.list + 1] = name
			else
				local old = casts.refused[name]
				casts.refused[name] = { at = now, n = (old and old.n or 0) + 1 }
				if name == "grasp" and sent.kind ~= "self" then
					casts.graspSelf = true
				end
				if sent.anchor ~= nil then
					casts.refusedAnchors = casts.refusedAnchors or {}
					casts.refusedAnchors[sent.anchor] = true
				end
				X.Log(
					"mass-refused",
					0,
					"mass-cast-refused spell=%s secs=%.1f n=%d kind=%s name=%s dist=%.0f distNow=%.0f mode=%d modeNow=%d",
					name,
					now - sent.at,
					casts.refused[name].n,
					sent.kind or "-",
					sent.name or "-",
					sent.dist or -1,
					(sent.anchor ~= nil and Fu.IsValid(sent.anchor)) and GetUnitToUnitDistance(bot, sent.anchor) or -1,
					sent.mode or -1,
					bot:GetActiveMode()
				)
			end
		end
	end
	return casts
end

-- A refused spell is tried once more, 1s later (game 129: the 1614-1629 Mass ended casts=- after one refusal each).
local function RetryOk(casts, name)
	local refused = casts.refused[name]
	return refused == nil or refused.n < 2 and DotaTime() - refused.at >= 1.0
end

function X.MassCasts()
	local casts = X.MassCastState()
	local horrorsOk = RetryOk(casts, "horrors")
		and casts.sent.horrors == nil
		and Fu.CanCastAbility(cosmicHorrorsAbility)
	local graspOk = RetryOk(casts, "grasp")
		and casts.sent.grasp == nil
		and bot._bexGraspSelfAt == nil
		and Fu.CanCastAbility(eldritchGraspAbility)
	-- The Tendril after the Shriek (MassTick asks the Shriek first) and never while it runs, not even in danger (it is no
	-- save; the other spells wait in X.ShriekCastHold): in the live game of 2026-12-13 a spell order during the Mass
	-- Shriek may have cut it (t=2297 Grasp, Shriek ended at 1.6s; t=2581 Horrors, ended at 0.6s; t=1571 a Grasp did not).
	local tendrilOk = RetryOk(casts, "tendril")
		and casts.sent.tendril == nil
		and bot._bexShriek == nil
		and bot._bexPending == nil
		and Fu.CanCastAbility(tendrilAbility)
	if not (horrorsOk or graspOk or tendrilOk) then
		return false
	end
	context = AbilityContext.Build(bot)
	hpRatio = context.hp
	botTarget = context.target
	nearbyEnemies = context.enemies
	nearbyAllies = context.allies
	-- Two or more heroes in its reach: before Cosmic Horrors and Eldritch Grasp, as outside the Mass (X.TendrilFirst).
	if tendrilOk then
		local desire, location, why, heroes, score, targetName = X.ConsiderTendril(true)
		if desire > 0 then
			X.LogTendril(
				location,
				why,
				heroes,
				score,
				targetName,
				horrorsOk and "horrors" or (graspOk and "grasp" or "-"),
				true
			)
			X.MassOrder(casts, "tendril", tendrilAbility)
			bot:Action_UseAbilityOnLocation(tendrilAbility, location)
			return true
		end
	end
	if horrorsOk then
		local castRange = cosmicHorrorsAbility:GetCastRange()
		local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
		if radius <= 0 then
			radius = 275
		end
		local delay = cosmicHorrorsAbility:GetCastPoint() + 0.75
		local best, bestCount = nil, 0
		for _, enemy in pairs(nearbyEnemies) do
			if Hittable(enemy) and Fu.IsInRange(bot, enemy, castRange - 50) then
				local count = #HittableHeroesNear(enemy:GetLocation(), radius)
				if count > bestCount then
					best, bestCount = enemy, count
				end
			end
		end
		if best ~= nil then
			local predicted = Fu.GetCorrectLoc(best, delay)
			local reach = GetUnitToLocationDistance(bot, predicted)
			local reachMax = BexRules.HorrorsReachMax(castRange, radius)
			if BexRules.HorrorsHold(reach, reachMax) then
				X.LogHorrorsHold(reach, reachMax)
			else
				local location = X.ClampToRange(predicted, castRange - 25)
				X.Log(
					"horrors",
					3,
					"cosmic-horrors why=mass heroes=%d dist=%.0f reach=%.0f range=%.0f radius=%.0f max=%.0f over=%.0f",
					bestCount,
					GetUnitToLocationDistance(bot, location),
					reach,
					castRange,
					radius,
					reachMax,
					reach - reachMax
				)
				X.EngorgeAfter("horrors")
				X.MassOrder(casts, "horrors", cosmicHorrorsAbility)
				bot:Action_UseAbilityOnLocation(cosmicHorrorsAbility, location)
				return true
			end
		end
	end
	if graspOk then
		local graspDesire, anchor, kind
		local refusedAnchors = casts.refusedAnchors or {}
		if casts.graspSelf and not bot._bexGraspSelfRefused and not refusedAnchors[bot] then
			local tentacleRange = eldritchGraspAbility:GetSpecialValueInt("tentacle_range")
			if tentacleRange <= 0 then
				tentacleRange = 425
			end
			if #HittableHeroesNear(bot:GetLocation(), tentacleRange) >= 1 then
				graspDesire, anchor = BOT_ACTION_DESIRE_HIGH, bot
				X.Log("grasp", 3, "eldritch-grasp anchor=bex kind=self heroes=1 score=0 why=mass-self")
			end
		else
			graspDesire, anchor, kind = X.ConsiderEldritchGrasp(true, casts.refusedAnchors)
		end
		if graspDesire ~= nil and graspDesire > 0 and anchor ~= nil then
			X.MassOrder(casts, "grasp", eldritchGraspAbility)
			local sent = casts.sent.grasp
			sent.kind = anchor == bot and "self" or (kind or "unit")
			sent.anchor, sent.name, sent.dist, sent.mode =
				anchor, Short(anchor), GetUnitToUnitDistance(bot, anchor), bot:GetActiveMode()
			bot:Action_UseAbilityOnEntity(eldritchGraspAbility, anchor)
			return true
		end
	end
	return false
end

-- A cast location no farther than range from Bex (game 129, 1618: a Horrors aim 1068 away, beyond the 900 range).
function X.ClampToRange(location, range)
	local origin = bot:GetLocation()
	local dx, dy = location.x - origin.x, location.y - origin.y
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist <= range or dist < 1 then
		return location
	end
	return Vector(origin.x + dx / dist * range, origin.y + dy / dist * range, location.z)
end

-- A spell order inside the Mass: the lock, the hold over its cast point, and the refusal check (X.MassCasts).
function X.MassOrder(casts, name, ability)
	local now = DotaTime()
	casts.sent[name] = { at = now, ability = ability }
	X.NoteShriekOrder(name)
	X.MassLock(ability)
	bot._castHoldUntil = math.max(bot._castHoldUntil or now, now + ability:GetCastPoint() + MASS_LOCK + 0.1)
	bot._bexHoldWantAt = now
end

-- Engorge (bex_engorge, only in The Howling Mass): NO_TARGET, radius 350, enemies swallowed for engorge_duration 2.0
-- and invulnerable meanwhile. Rules in BexRules.Engorge (finish / save / tower). Returns desire, why, goal (where to
-- roll while they are swallowed: the tower, or the middle of our heroes), dir, heroes.
function X.ConsiderEngorge()
	if not Fu.CanCastAbility(engorgeAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local radius = engorgeAbility:GetSpecialValueInt("radius")
	if radius <= 0 then
		radius = 350
	end
	local damage = engorgeAbility:GetSpecialValueInt("engorge_damage")
	if damage <= 0 then
		damage = 150
	end
	local heroes = HittableHeroesNear(bot:GetLocation(), radius - 25)
	local killable, allyDying, killSoon, mad = 0, false, false, 0
	for _, enemy in ipairs(heroes) do
		-- A Mad hero (BexRules.Engorge: no swallow while he hits himself and his allies).
		if enemy:HasModifier("modifier_bex_madness_debuff") then
			mad = mad + 1
		end
		if Fu.CanKillTarget(enemy, damage, DAMAGE_TYPE_MAGICAL) then
			killable = killable + 1
		end
		-- A hero under 40% with one of our heroes within 800: a kill our team is about to make.
		if Fu.GetHP(enemy) < 0.4 then
			for _, ally in pairs(Fu.GetAlliesNearLoc(enemy:GetLocation(), 800) or {}) do
				if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
					killSoon = true
				end
			end
		end
		for _, ally in pairs(Fu.GetAlliesNearLoc(enemy:GetLocation(), 400) or {}) do
			if
				ally ~= bot
				and Fu.IsValidHero(ally)
				and not ally:IsIllusion()
				and Fu.GetHP(ally) < 0.3
				and ally:WasRecentlyDamagedByAnyHero(1.0)
			then
				allyDying = true
			end
		end
	end
	-- Our nearest tower within reach, else the middle of our heroes there.
	local goal, towerDist = nil, nil
	for _, tower in pairs(bot:GetNearbyTowers(BexRules.ENGORGE_AHEAD, false) or {}) do
		if Fu.IsValidBuilding(tower) then
			local dist = GetUnitToUnitDistance(bot, tower)
			if towerDist == nil or dist < towerDist then
				goal, towerDist = tower:GetLocation(), dist
			end
		end
	end
	local alliesAhead, sumX, sumY = 0, 0, 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(bot:GetLocation(), BexRules.ENGORGE_AHEAD) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local loc = ally:GetLocation()
			alliesAhead, sumX, sumY = alliesAhead + 1, sumX + loc.x, sumY + loc.y
		end
	end
	local cast, why, dir = BexRules.Engorge({
		heroesIn = #heroes,
		shrieking = bot._bexShriek ~= nil,
		killable = killable,
		allyDying = allyDying,
		towerDist = towerDist,
		alliesAhead = alliesAhead,
		stall = BexRules.StallReady(X.StallSpells()),
		killSoon = killSoon,
		mad = mad,
	})
	if not cast then
		-- [SHy-BEX] engorge-skip why=mad: once per 3s.
		if why == "mad" and DotaTime() >= (bot._bexEngorgeMadLogAt or -99) then
			bot._bexEngorgeMadLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-BEX] t=%.0f bex engorge-skip why=mad mad=%d heroes=%d killable=%d",
					DotaTime(),
					mad,
					#heroes,
					killable
				)
			)
		end
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if dir == "allies" then
		goal = Vector(sumX / alliesAhead, sumY / alliesAhead, bot:GetLocation().z)
	elseif dir ~= "tower" then
		goal = nil
	end
	return BOT_ACTION_DESIRE_HIGH, why, goal, dir, #heroes
end

-- Shriek, Cosmic Horrors and Eldritch Grasp for BexRules.StallReady.
function X.StallSpells()
	local spells = {}
	for _, ability in ipairs({ shriekAbility, cosmicHorrorsAbility, eldritchGraspAbility }) do
		spells[#spells + 1] = {
			trained = ability:IsTrained(),
			ready = Fu.CanCastAbility(ability),
			cd = ability:GetCooldownTimeRemaining(),
			affordable = bot:GetMana() >= ability:GetManaCost(),
		}
	end
	return spells
end

-- Inside the engorge_duration (2.0s, + 0.3 for the cast point) after an Engorge order.
function X.Swallowing()
	local engorge = bot._bexEngorge
	return engorge ~= nil and engorge.endAt == nil and DotaTime() - engorge.at < 2.3
end

-- Engorge after the order: one probe 0.5s in (the swallowed heroes' state and modifier names, for the skip rule), and
-- the end line at the ejection (engorge-end ejected= dir= towerDist=). The 3s after it, a Shriek or Horrors says
-- engorge-after spell= (X.EngorgeAfter).
function X.TrackEngorge()
	local engorge = bot._bexEngorge
	if engorge == nil then
		return
	end
	local now = DotaTime()
	local age = now - engorge.at
	if not engorge.probed and age >= 0.5 then
		engorge.probed = true
		local names, invulnerable, seen = {}, 0, 0
		for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), 600) or {}) do
			if Fu.IsValidHero(enemy) then
				seen = seen + 1
				if enemy:IsInvulnerable() then
					invulnerable = invulnerable + 1
				end
				for i = 0, (enemy:NumModifiers() or 0) - 1 do
					local name = enemy:GetModifierName(i)
					if type(name) == "string" and string.find(name, "bex", 1, true) then
						names[#names + 1] = name
					end
				end
			end
		end
		X.Log(
			"engorge-probe",
			0,
			"engorge-probe secs=%.1f seen=%d invulnerable=%d mods=%s",
			age,
			seen,
			invulnerable,
			#names > 0 and table.concat(names, ",") or "-"
		)
	end
	if engorge.endAt == nil and age >= 2.3 then
		engorge.endAt = now
		X.Log(
			"engorge-end",
			0,
			"engorge-end why=%s ejected=%d dir=%s towerDist=%.0f",
			engorge.why,
			#HittableHeroesNear(bot:GetLocation(), 700),
			engorge.dir,
			engorge.dir == "tower" and engorge.goal ~= nil and GetUnitToLocationDistance(bot, engorge.goal) or -1
		)
	end
end

-- A Shriek or Horrors in the 3s after an ejection.
function X.EngorgeAfter(spell)
	local engorge = bot._bexEngorge
	if engorge ~= nil and engorge.endAt ~= nil and DotaTime() - engorge.endAt <= 3 then
		X.Log(
			"engorge-after",
			3,
			"engorge-after spell=%s heroes=%d",
			spell,
			#HittableHeroesNear(bot:GetLocation(), 700)
		)
	end
end

-- Tendril from Beyond (bex_tendril, Scepter, IsGrantedByScepter, hidden until then): POINT | AOE, AbilityCastRange 900,
-- AbilityCastPoint 0.3, AbilityCooldown 60, AbilityManaCost 250, AbilityDuration 22; attack_range 800, damage 350
-- magical slam in a line, madness_on_hit 15, slow_pct -100 for slow_duration 0.25. Two or more enemy heroes in its
-- reach, in any mode (live game 2026-12-13, t=2940: four heroes, Bex in the push mode, so the old fight gate never
-- asked): to one side of the group on its long axis (BexRules.TendrilLineSpot), "group" when a slam's line holds two
-- or more, "reach" when only the reach does. In a fight (not inMass) also on the fight target ("target", the old spot).
-- Returns desire, location, why, heroes, the spot's score (line, lineAvg, target) and the target's name.
function X.ConsiderTendril(inMass)
	if not Fu.CanCastAbility(tendrilAbility) then
		return BOT_ACTION_DESIRE_NONE, nil, nil, 0
	end
	local castRange = tendrilAbility:GetCastRange()
	local attackRange = tendrilAbility:GetSpecialValueInt("attack_range")
	if attackRange <= 0 then
		attackRange = 800
	end
	local points, units, targetPoint = {}, {}, nil
	for _, enemy in pairs(nearbyEnemies) do
		if Hittable(enemy) and Fu.IsInRange(bot, enemy, castRange + attackRange - 100) then
			local loc = enemy:GetLocation()
			points[#points + 1] = { x = loc.x, y = loc.y, mad = math.max(0, (X.Madness(enemy))) }
			units[#points] = enemy
			if enemy == botTarget then
				targetPoint = points[#points]
			end
		end
	end
	local origin = bot:GetLocation()
	local best =
		BexRules.TendrilLineSpot(origin.x, origin.y, points, { castRange = castRange, attackRange = attackRange })
	if best == nil then
		return BOT_ACTION_DESIRE_NONE, nil, nil, 0
	end
	if best.reach >= 2 then
		local why = best.line >= 2 and "group" or "reach"
		return BOT_ACTION_DESIRE_HIGH,
			Vector(best.x, best.y, origin.z),
			why,
			best.reach,
			best,
			best.target ~= nil and Short(units[best.target]) or "-"
	end
	if inMass or not (context.isEngaging or context.isTeamFight) then
		return BOT_ACTION_DESIRE_NONE, nil, nil, 0
	end
	local x, y, heroes = BexRules.TendrilSpot(origin.x, origin.y, points, castRange, attackRange, 400)
	local spot = Vector(x, y, origin.z)
	if context.isEngaging and targetPoint ~= nil then
		local dx, dy = targetPoint.x - x, targetPoint.y - y
		if dx * dx + dy * dy <= attackRange * attackRange then
			return BOT_ACTION_DESIRE_HIGH, spot, "target", heroes
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil, 0
end

-- [SHy-BEX] tendril why= heroes= dist= line= lineAvg= target= before= (tendril-mass ... inside The Howling Mass), and
-- the probe: X.CheckTendrilProbe reads the cooldown 1s later.
function X.LogTendril(location, why, heroes, score, targetName, before, inMass)
	X.Log(
		"tendril",
		5,
		"%s why=%s heroes=%d dist=%.0f line=%d lineAvg=%.1f target=%s before=%s mp=%.2f",
		inMass and "tendril-mass" or "tendril",
		why,
		heroes or 0,
		GetUnitToLocationDistance(bot, location),
		score ~= nil and score.line or 0,
		score ~= nil and score.lineAvg or 0,
		targetName or "-",
		before or "-",
		bot:GetMana() / math.max(1, bot:GetMaxMana())
	)
	bot._bexTendrilProbe = { at = DotaTime(), why = why, mass = inMass == true }
end

-- 1s after a Tendril order (cast point 0.3): a cooldown means the game took it. Whether the game takes it inside The
-- Howling Mass is unverified (Shriek and Grasp are taken there; game 129 and the live game of 2026-12-13 show refused
-- Horrors and Grasp orders), so every order gets one answer: tendril-result taken=yes|no mass=yes|no.
function X.CheckTendrilProbe()
	local probe = bot._bexTendrilProbe
	if probe == nil or DotaTime() - probe.at < 1.0 then
		return
	end
	bot._bexTendrilProbe = nil
	if DotaTime() - probe.at > 3 then
		return
	end
	local cooldown = tendrilAbility:GetCooldownTimeRemaining()
	X.Log(
		"tendril-result",
		0,
		"tendril-result taken=%s mass=%s why=%s cd=%.1f",
		cooldown > 0 and "yes" or "no",
		probe.mass and "yes" or "no",
		probe.why or "-",
		cooldown
	)
end

-- The spell the group Tendril goes before (the old order: The Howling Mass, then the combo's and fight's Cosmic Horrors
-- and Eldritch Grasp): the first of them castable now, or "-". Read from castability only, so no other rule runs.
function X.TendrilBefore()
	if Fu.CanCastAbility(howlingMassAbility) then
		return "mass"
	end
	if Fu.CanCastAbility(cosmicHorrorsAbility) then
		return "horrors"
	end
	if Fu.CanCastAbility(eldritchGraspAbility) then
		return "grasp"
	end
	return "-"
end

-- The group Tendril first (maintainer, live game 2026-12-13, 49:00: "bex did not cast tendril onto group of enemies";
-- t=2941-2958: the Mass, the Shriek and the Grasp went out with four heroes in reach and the Tendril ready since
-- t=2767): two or more enemy heroes in its reach beat The Howling Mass, the combo, Cosmic Horrors and Eldritch Grasp.
-- Not while a combo or the lane combo is under way (its timing). Returns true when the order went out.
function X.TendrilFirst()
	if bot._bexCombo ~= nil or bot._bexLaneCombo ~= nil then
		return false
	end
	local desire, location, why, heroes, score, targetName = X.ConsiderTendril(false)
	if desire <= 0 or why == "target" then
		return false
	end
	X.LogTendril(location, why, heroes, score, targetName, X.TendrilBefore(), false)
	Fu.SetQueuePtToINT(bot, true)
	bot:ActionQueue_UseAbilityOnLocation(tendrilAbility, location)
	X.Lock(tendrilAbility, tendrilAbility:GetCastPoint())
	return true
end

-- The combo (#406). Maintainer trial, 2026-12-12: "cast 2nd skill to an ally unit/building near many enemies and
-- instantly followed by skill 1. then scream 3rd skill towards those rooted enemies". Redesigned on the skill effects
-- and ranges (maintainer, 2026-12-13: "do bex cast grasp on buildings or units near enemy group? i'm still exploring the
-- combo, whether grasp -> horror -> shriek. please design the combo based on the skill effect and cast range. the range
-- is short enough to make her in danger"; game 130: 39 Grasps, 34 of them on one hero; 4 combos, one landed fully).
-- Game data (npc_dota_hero_bex.txt, client 7029): Eldritch Grasp cast range 700, cast point 0, tentacle_range 425-575,
-- latch_range 650-800 (the latch snaps beyond it), slow_pct 25-40, duration 3.0 then a pull to tentacle_pull_to_range
-- 150 at pull_speed 1800; Cosmic Horrors range 900, lands 1.05s after the order, impact_radius 275, root 1.0-2.5;
-- Shriek range 1100, cast point 0.3, projectile_speed 1500.
--   Grasp first (an anchor with enemy heroes in tentacle_range, BexRules.ComboAnchorScore; two or more preferred, one
--   is enough since live game 131): Eldritch Grasp on it; during the 3s she walks back to BexRules.ComboBackSpot (950
--   from the anchor, 1050 with Aether Lens: inside the Shriek's range, while the latched heroes are slowed and
--   tethered); Cosmic Horrors at the anchor, ordered to land when the pull does (BexRules.ComboTiming); Shriek at the
--   anchor from there, timed to reach the clump then.
--   Horror first (no anchor with two, one Horrors circle roots two; it beats a one-hero anchor): Cosmic Horrors on
--   them, at most graspRange - 50 from her (BexRules.HorrorsSpotCap: Horrors reach 900, Grasp only 700; live game 132),
--   Eldritch Grasp on a horror that spawned near that spot, after a short walk into Grasp range of it when needed
--   (BexRules.HorrorGraspStep), the Shriek at the rooted heroes at once. No horror: combo-horror-scan lists every unit
--   named bex_cosmic_horror in the unit lists.
-- Gates (BexRules.ComboGate): all three ready with their mana, not in a hard retreat, toDie not under COMBO_SECONDS, no
-- unlatched enemy hero within COMBO_CLOSE of her.
-- Unverified, so logged: whether the root stops the pull (combo-end pulled= against rooted=; game 130 t=3860 read
-- rooted=2 pulled=2 with the old order, one sample; if a game shows the root cancels it, the Horrors must land after
-- the pull), and whether a Cosmic Horror is a valid Grasp target (grasp-horror-ok / grasp-horror-refused).
-- [SHy-BEX] combo variant= anchor= kind= caught= step=grasp|back|horrors|shriek at= dist=, combo-skip why= toDie=,
-- combo-end variant= caught= rooted= shriekHits= pulled= planned= how= secs= minEnemyDist=.

local function TentacleRange()
	local range = eldritchGraspAbility:GetSpecialValueInt("tentacle_range")
	return range > 0 and range or 425
end

local function ImpactRadius()
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	return radius > 0 and radius or 275
end

-- tentacle_pull_to_range 150, pull_speed 1800, duration 3.0 (the pull delay) of Eldritch Grasp.
local function PullTo()
	local range = eldritchGraspAbility:GetSpecialValueInt("tentacle_pull_to_range")
	return range > 0 and range or 150
end

local function PullSpeed()
	local speed = eldritchGraspAbility:GetSpecialValueInt("pull_speed")
	return speed > 0 and speed or 1800
end

local function PullDelay()
	local delay = eldritchGraspAbility:GetSpecialValueFloat("duration") or 0
	return delay > 0 and delay or 3.0
end

local function Points(units, delay)
	local points = {}
	for _, unit in ipairs(units) do
		local loc = delay and Fu.GetCorrectLoc(unit, delay) or unit:GetLocation()
		points[#points + 1] = { x = loc.x, y = loc.y }
	end
	return points
end

-- The middle of some units (nil for none).
local function Middle(units)
	if #units == 0 then
		return nil
	end
	local x, y = 0, 0
	for _, unit in ipairs(units) do
		local loc = unit:GetLocation()
		x, y = x + loc.x, y + loc.y
	end
	return Vector(x / #units, y / #units, bot:GetLocation().z)
end

-- Enemy heroes near Bex that carry a modifier (the latch or the root).
local function HeroesWith(modifier)
	local heroes = {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) and enemy:HasModifier(modifier) then
			heroes[#heroes + 1] = enemy
		end
	end
	return heroes
end

-- How many of the points lie within radius of a location.
local function CountNear(points, location, radius)
	local count = 0
	for _, point in ipairs(points) do
		local dx, dy = point.x - location.x, point.y - location.y
		if dx * dx + dy * dy <= radius * radius then
			count = count + 1
		end
	end
	return count
end

-- The horror-first Cosmic Horrors spot: the densest spot (x, y), at most graspRange - 50 from her
-- (BexRules.HorrorsSpotCap, live game 132).
function X.HorrorsComboSpot(x, y, graspRange)
	local origin = bot:GetLocation()
	local cx, cy = BexRules.HorrorsSpotCap(origin.x, origin.y, x, y, graspRange)
	return Vector(cx, cy, origin.z)
end

-- How far from the Horrors spot a horror can be: horror_eject_range_max 400 + horror_overshoot_range 150 from the hit
-- hero (bex_cosmic_horrors, client 7029; read from the key names, unverified), with 50 for the hero's own room.
local function HorrorSearch()
	local eject = cosmicHorrorsAbility:GetSpecialValueInt("horror_eject_range_max")
	local overshoot = cosmicHorrorsAbility:GetSpecialValueInt("horror_overshoot_range")
	return (eject > 0 and eject or 400) + (overshoot > 0 and overshoot or 150) + 50
end

-- A Cosmic Horror of Bex's within `radius` of (near), the nearest to it (live game 132: the old search only looked
-- within Grasp range of her, and a horror that landed 700-900 away was never found).
local function HorrorNear(near, radius)
	local best, bestDist = nil, math.huge
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		if Fu.IsValid(unit) and string.find(unit:GetUnitName(), HORROR_UNIT, 1, true) then
			local dist = GetUnitToLocationDistance(unit, near)
			if dist <= radius and dist < bestDist then
				best, bestDist = unit, dist
			end
		end
	end
	return best
end

-- [SHy-BEX] combo-horror-scan (live game 132): on a horror-first Grasp step with no horror to Grasp, every unit whose
-- name has "bex_cosmic_horror" in the allied, allied-other, allied-creep, enemy and all-unit lists: name, team, the lists
-- that hold it, its distance to her (dBex) and to the Horrors spot (dSpot). Settles whether the horror is listed at
-- all, and where it went. rooted: enemy heroes rooted now (a horror spawns only for a hero hit).
function X.LogHorrorScan(combo, why, horror)
	local lists = {
		{ "allies", UNIT_LIST_ALLIES },
		{ "alliedOther", UNIT_LIST_ALLIED_OTHER },
		{ "alliedCreeps", UNIT_LIST_ALLIED_CREEPS },
		{ "enemies", UNIT_LIST_ENEMIES },
		{ "all", UNIT_LIST_ALL },
	}
	local found, order = {}, {}
	for _, list in ipairs(lists) do
		if list[2] ~= nil then
			for _, unit in pairs(GetUnitList(list[2]) or {}) do
				if Fu.IsValid(unit) and string.find(unit:GetUnitName() or "", "bex_cosmic_horror", 1, true) then
					if found[unit] == nil then
						found[unit] = {}
						order[#order + 1] = unit
					end
					table.insert(found[unit], list[1])
				end
			end
		end
	end
	local spot = combo.spot or bot:GetLocation()
	local parts = {}
	for i, unit in ipairs(order) do
		if i > 6 then
			break
		end
		parts[#parts + 1] = string.format(
			"%s/team=%d/lists=%s/dBex=%.0f/dSpot=%.0f",
			string.gsub(unit:GetUnitName(), "npc_dota_bex_", ""),
			unit:GetTeam() or -1,
			table.concat(found[unit], "+"),
			GetUnitToUnitDistance(bot, unit),
			GetUnitToLocationDistance(unit, spot)
		)
	end
	X.Log(
		"combo-horror-scan",
		5,
		"combo-horror-scan variant=%s why=%s horror=%s rooted=%d horrors=%d units=%s",
		combo.variant,
		why,
		horror ~= nil and string.format("%.0f", GetUnitToUnitDistance(bot, horror)) or "none",
		#HeroesWith(ROOT_MODIFIER),
		#order,
		#parts > 0 and table.concat(parts, ",") or "-"
	)
end

-- Whether an enemy tower's reach (850) covers a spot (a failed lookup counts as no tower).
function X.TowerNearLoc(location)
	local ok, near = pcall(Fu.IsLocHaveTower, 850, true, location)
	return ok and near == true
end

-- The lane combo's glob spot (BexRules.LaneComboSpot) and its gate (BexRules.LaneComboGate), or nil. Returns the spot, the
-- enemy lane creeps and the enemy heroes inside the glob's circle there. Heroes are taken where they will be when it
-- lands (cast point + 0.75s flight).
function X.LaneComboSpot(radius)
	if bot._bexLaneCombo ~= nil or bot._bexCombo ~= nil or bot._bexPending ~= nil or bot._bexShriek ~= nil then
		return nil
	end
	local gate = {
		learned = shriekAbility:GetLevel() > 0 and cosmicHorrorsAbility:GetLevel() > 0,
		shriekCd = shriekAbility:GetCooldownTimeRemaining(),
		mana = bot:GetMana(),
		cost = X.ComboCost(),
		nearTower = false,
		hpRatio = hpRatio,
		enemyHeroes = 0,
	}
	if not BexRules.LaneComboGate(gate) then
		return nil
	end
	local castRange = cosmicHorrorsAbility:GetCastRange()
	local delay = cosmicHorrorsAbility:GetCastPoint() + 0.75
	local points = {}
	for _, enemy in pairs(nearbyEnemies) do
		if Hittable(enemy) then
			local loc = Fu.GetCorrectLoc(enemy, delay)
			points[#points + 1] = { x = loc.x, y = loc.y, hero = true }
		end
	end
	if #points == 0 then
		return nil
	end
	local enemyHeroes = #points
	for _, creep in pairs(bot:GetNearbyLaneCreeps(castRange + radius, true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local loc = creep:GetLocation()
			points[#points + 1] = { x = loc.x, y = loc.y, hero = false }
		end
	end
	local origin = bot:GetLocation()
	local x, y, creeps, heroes =
		BexRules.LaneComboSpot({ points = points, radius = radius, ox = origin.x, oy = origin.y, range = castRange })
	if x == nil then
		return nil
	end
	local spot = Vector(x, y, origin.z)
	gate.nearTower = X.NearEnemyTower() or X.TowerNearLoc(spot)
	gate.enemyHeroes = enemyHeroes
	local ok, why = BexRules.LaneComboGate(gate)
	if not ok then
		X.Log("lane-combo-skip", 5, "lane-combo-skip why=%s creeps=%d heroes=%d", why, creeps, heroes)
		return nil
	end
	return spot, creeps, heroes
end

-- The glob of a lane combo is ordered (X.SkillsComplement): the combo starts at its first step.
function X.StartLaneCombo(spot)
	local plan = bot._bexLanePlan or {}
	local root = bot._bexRoot
	local now = DotaTime()
	local landAt = root ~= nil and root.landAt or now + cosmicHorrorsAbility:GetCastPoint() + 0.75
	bot._bexLaneCombo =
		{ step = "horrors", at = now, spot = spot, creeps = plan.creeps or 0, heroes = plan.heroes or 0 }
	bot._bexLaneSpawn =
		{ spot = spot, landAt = landAt, plannedCreeps = plan.creeps or 0, plannedHeroes = plan.heroes or 0 }
	X.LogLaneCombo("horrors", bot._bexLaneCombo)
end

-- A farm glob is ordered: measure what it hits when it lands, like a lane combo's (X.TrackLaneCombo prints
-- horrors-spawned ... why=farm). Maintainer, live game 187: "bex threw horror without any valid target. it hit nothing".
function X.StartFarmSpawn(spot)
	bot._bexLaneSpawn = {
		spot = spot,
		landAt = DotaTime() + cosmicHorrorsAbility:GetCastPoint() + 0.75,
		plannedCreeps = X.FarmShriekCreepsNear(spot, ImpactRadius()),
		plannedHeroes = 0,
		why = "farm",
	}
end

-- [SHy-BEX] lane-combo step=horrors|shriek|grasp: once per step.
function X.LogLaneCombo(step, combo)
	X.Log(
		"lane-combo-" .. step,
		0,
		"lane-combo step=%s spot=%.0f,%.0f creeps=%d heroes=%d mana=%.0f",
		step,
		combo.spot.x,
		combo.spot.y,
		combo.creeps,
		combo.heroes,
		bot:GetMana()
	)
end

function X.DropLaneCombo(why)
	local combo = bot._bexLaneCombo
	if combo ~= nil then
		X.Log("lane-combo-end", 0, "lane-combo end why=%s step=%s", why, combo.step)
	end
	bot._bexLaneCombo = nil
end

-- Every think, channelling or not: the combo's timeouts, whether its Shriek ran, and the horrors-spawned count.
function X.TrackLaneCombo()
	local spawn = bot._bexLaneSpawn
	if spawn ~= nil then
		local now = DotaTime()
		local radius = ImpactRadius()
		if spawn.hitCreeps == nil and now >= spawn.landAt + 0.05 then
			local creeps = 0
			for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
				if Fu.IsValid(creep) and GetUnitToLocationDistance(creep, spawn.spot) <= radius then
					creeps = creeps + 1
				end
			end
			if spawn.why == "farm" then
				for _, creep in pairs(bot:GetNearbyNeutralCreeps(1600) or {}) do
					if Fu.IsValid(creep) and GetUnitToLocationDistance(creep, spawn.spot) <= radius then
						creeps = creeps + 1
					end
				end
			end
			spawn.hitCreeps, spawn.hitHeroes = creeps, #HittableHeroesNear(spawn.spot, radius)
		end
		if now >= spawn.landAt + 1.0 then
			local count = 0
			for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
				if
					Fu.IsValid(unit)
					and string.find(unit:GetUnitName(), HORROR_UNIT, 1, true)
					and GetUnitToLocationDistance(unit, spawn.spot) <= radius + HorrorSearch()
				then
					count = count + 1
				end
			end
			X.Log(
				"horrors-spawned",
				0,
				"horrors-spawned n=%d creepsHit=%d heroesHit=%d plannedCreeps=%d plannedHeroes=%d why=%s",
				count,
				spawn.hitCreeps or -1,
				spawn.hitHeroes or -1,
				spawn.plannedCreeps,
				spawn.plannedHeroes,
				spawn.why or "lane-combo"
			)
			bot._bexLaneSpawn = nil
		end
	end
	local combo = bot._bexLaneCombo
	if combo == nil then
		return
	end
	local now = DotaTime()
	local age = now - combo.at
	if bot._bexShriek ~= nil then
		combo.sawShriek = true
	end
	if age > 12 then
		X.DropLaneCombo("timeout")
	elseif
		combo.step == "horrors"
		and age > cosmicHorrorsAbility:GetCastPoint() + 0.5
		and cosmicHorrorsAbility:GetCooldownTimeRemaining() <= 0
	then
		X.DropLaneCombo("glob-not-cast")
	elseif
		combo.step == "shriek"
		and not combo.sawShriek
		and bot._bexPending == nil
		and bot._bexShriek == nil
		and now - combo.shriekAt > 1.5
	then
		X.DropLaneCombo("shriek-not-started")
	end
end

-- The combo's orders, from X.SkillsComplement (only reached while no Shriek runs and no order is pending). horrors: the
-- Shriek goes out once the glob is past its cast point, at the glob's spot (the spot counts as rooted, no root gate: the
-- glob is in the air, 1.05s from the order). shriek: when it is over (ended or broken), Eldritch Grasp on an allied unit
-- whose grab area holds an enemy hero left near the spot. Returns true when it holds or gave an order.
function X.TickLaneCombo()
	local combo = bot._bexLaneCombo
	if combo == nil then
		return false
	end
	local now = DotaTime()
	if combo.step == "horrors" then
		local age = now - combo.at
		if age < cosmicHorrorsAbility:GetCastPoint() + 0.05 then
			return true
		end
		if #HittableHeroesNear(combo.spot, ImpactRadius() + 250) == 0 then
			X.DropLaneCombo("no-hero")
			return false
		end
		if not Fu.CanCastAbility(shriekAbility) then
			if age < 1.2 then
				return true
			end
			X.DropLaneCombo("shriek-not-ready")
			return false
		end
		combo.step, combo.shriekAt = "shriek", now
		X.LogLaneCombo("shriek", combo)
		X.CastShriek(combo.spot, "lane-combo", combo.creeps, "-")
		return true
	end
	if combo.step == "shriek" and combo.sawShriek then
		combo.step, combo.graspAt = "grasp", now
	end
	if combo.step ~= "grasp" then
		return false
	end
	local near = #HittableHeroesNear(combo.spot, 700)
	local anchor = nil
	if near > 0 then
		local desire, unit = X.ConsiderEldritchGrasp(true)
		if desire > 0 then
			anchor = unit
		end
	end
	local ok, why = BexRules.LaneComboGrasp({
		shriekOver = true,
		heroesNear = near,
		graspReady = Fu.CanCastAbility(eldritchGraspAbility),
		anchor = anchor,
	})
	if ok then
		X.LogLaneCombo("grasp", combo)
		bot._bexLaneCombo = nil
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(eldritchGraspAbility, anchor)
		X.Lock(eldritchGraspAbility, 0)
		return true
	end
	if why == "no-hero" or now - combo.graspAt > 2.0 then
		X.DropLaneCombo("grasp-" .. why)
	end
	return false
end

-- How far from the anchor she waits (BexRules.ComboBackDist).
function X.ComboBackDist()
	return BexRules.ComboBackDist(cosmicHorrorsAbility:GetCastRange(), ImpactRadius(), PullTo())
end

-- Her wait spot for an anchor at anchorLoc with the enemy heroes `heroes` around it (BexRules.ComboBackSpot).
function X.ComboBackSpot(anchorLoc, heroes, backDist)
	local origin = bot:GetLocation()
	local middle = Middle(heroes) or anchorLoc
	local x, y = BexRules.ComboBackSpot({
		ax = anchorLoc.x,
		ay = anchorLoc.y,
		bx = origin.x,
		by = origin.y,
		ex = middle.x,
		ey = middle.y,
		dist = backDist,
	})
	return Vector(x, y, origin.z)
end

-- The friendly unit for a Grasp-first combo (BexRules.ComboAnchorScore; Eldritch Grasp targets FRIENDLY HERO | BASIC |
-- BUILDING | OTHER, npc_dota_hero_bex.txt): allied towers, allied heroes, allied lane creeps, Bex's own horrors (until
-- the game refuses one), and from the allied unit list every other allied unit in range (barracks and other buildings,
-- summons, illusions, dominated creeps; live game 132 check), never Bex herself, a ward or a courier. nearSide: the
-- anchor is nearer our fountain than the caught heroes' middle; safe: from her wait spot every caught hero is beyond his
-- attack range + 150. Returns the anchor, its kind, the caught heroes, { nearSide, safe }, and for no anchor the closest
-- miss { unit, kind, score, heroes, why, n } (n: the candidates looked at) for the combo-anchor-none line.
function X.BestComboAnchor(range, tentacle)
	local best, bestKind, bestHeroes, bestInfo, bestScore = nil, nil, {}, nil, 0
	local miss = { heroes = -1, n = 0, why = "no-unit" }
	local seen = { [bot] = true }
	local fountain = Fu.GetTeamFountain()
	local backDist = X.ComboBackDist()
	local function consider(unit, kind)
		seen[unit] = true
		miss.n = miss.n + 1
		local anchorLoc = unit:GetLocation()
		local heroes = HittableHeroesNear(anchorLoc, tentacle)
		local score, why = 0, "caught"
		local nearSide, safe = false, true
		if #heroes >= BexRules.COMBO_MIN_CAUGHT then
			local middle = Middle(heroes)
			nearSide = Fu.GetLocationToLocationDistance(anchorLoc, fountain)
				<= Fu.GetLocationToLocationDistance(middle, fountain)
			local spot = X.ComboBackSpot(anchorLoc, heroes, backDist)
			for _, enemy in ipairs(heroes) do
				if GetUnitToLocationDistance(enemy, spot) <= enemy:GetAttackRange() + 150 then
					safe = false
				end
			end
			score, why = BexRules.ComboAnchorScore({
				kind = kind,
				caught = #heroes,
				nearSide = nearSide,
				safe = safe,
				allyHp = Fu.GetHP(unit),
				allyRetreating = kind == "hero" and Fu.IsRetreating(unit),
			})
		end
		if score > bestScore then
			best, bestKind, bestHeroes, bestScore = unit, kind, heroes, score
			bestInfo = { nearSide = nearSide, safe = safe }
		elseif best == nil and #heroes > miss.heroes then
			miss.unit, miss.kind, miss.score, miss.heroes, miss.why = unit, kind, score, #heroes, why or "score"
		end
	end
	for _, tower in pairs(bot:GetNearbyTowers(range, false) or {}) do
		if Fu.IsValidBuilding(tower) then
			consider(tower, "tower")
		end
	end
	for _, ally in pairs(nearbyAllies) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and Fu.IsInRange(bot, ally, range) then
			consider(ally, "hero")
		end
	end
	for _, creep in pairs(bot:GetNearbyLaneCreeps(range, false) or {}) do
		if Fu.IsValid(creep) then
			consider(creep, "creep")
		end
	end
	-- Every other allied unit in Grasp range: her horrors, buildings that are not towers, summons and illusions.
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		if not seen[unit] and Fu.IsValid(unit) and Fu.IsInRange(bot, unit, range) then
			local name = unit:GetUnitName() or ""
			local kind
			if string.find(name, HORROR_UNIT, 1, true) then
				kind = not bot._bexHorrorGraspRefused and "horror" or nil
			elseif
				string.find(name, "ward", 1, true)
				or string.find(name, "courier", 1, true)
				-- Her own Tendril from Beyond (npc_units.txt client 7029: IsOther 1, like a ward): the game refused
				-- it as a Grasp anchor (game 138, t=4433 combo-anchor-refused name=npc_dota_bex_tendril).
				or name == "npc_dota_bex_tendril"
				or (bot._bexAnchorRefused ~= nil and (bot._bexAnchorRefused[name] or 0) >= 2)
			then
				kind = nil
			elseif unit:IsBuilding() then
				kind = unit:IsTower() and "tower" or "building"
			elseif not (unit:IsHero() and not unit:IsIllusion()) then
				kind = "unit"
			end
			if kind ~= nil then
				consider(unit, kind)
			end
		end
	end
	if best ~= nil then
		miss = nil
	end
	return best, bestKind, bestHeroes, bestInfo, miss
end

-- [SHy-BEX] combo-anchor-none (live game 132: game 131 had no Grasp-first combo and no line said why), once per 10s
-- while a combo is considered and no anchor qualifies: best= the candidate with the most enemy heroes in tentacle_range
-- (none when no allied unit was in Grasp range), its kind, score, heroes, distance, why= (no-unit, caught: no enemy hero
-- in tentacle_range, ally-low, far-unsafe), n= the candidates, enemyDist= her nearest hittable enemy hero.
function X.LogAnchorNone(miss, graspRange, tentacle)
	local enemyDist = math.huge
	for _, enemy in pairs(nearbyEnemies) do
		if Hittable(enemy) then
			enemyDist = math.min(enemyDist, GetUnitToUnitDistance(bot, enemy))
		end
	end
	X.Log(
		"combo-anchor-none",
		10,
		"combo-anchor-none best=%s kind=%s score=%d heroes=%d dist=%.0f why=%s n=%d enemyDist=%.0f range=%d tentacle=%d",
		Short(miss.unit),
		miss.kind or "-",
		miss.score or 0,
		math.max(0, miss.heroes or 0),
		miss.unit ~= nil and GetUnitToUnitDistance(bot, miss.unit) or -1,
		miss.why or "-",
		miss.n or 0,
		enemyDist < math.huge and enemyDist or -1,
		graspRange,
		tentacle
	)
end

-- Seconds until she dies to the enemy heroes within 1400 (BexRules.ToDie, the retreat mode's estimate); nil when none
-- hits her.
function X.ToDie()
	local incoming = 0
	for _, enemy in pairs(bot:GetNearbyHeroes(1400, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			incoming = incoming + (enemy:GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_ALL) or 0)
		end
	end
	return BexRules.ToDie(bot:GetHealth(), incoming)
end

-- Plans a combo when all three spells and the mana are there, Bex is fighting and the gates are open
-- (BexRules.ComboGate, combo-skip why= when a combo was there to make). Returns the plan or nil.
function X.PlanCombo()
	if not (context.isEngaging or context.isTeamFight) or context.isRetreating or hpRatio < 0.45 then
		return nil
	end
	local cost = eldritchGraspAbility:GetManaCost() + cosmicHorrorsAbility:GetManaCost() + shriekAbility:GetManaCost()
	local readyNow = BexRules.ComboReady({
		graspReady = Fu.CanCastAbility(eldritchGraspAbility) and bot._bexGraspSelfAt == nil,
		horrorsReady = Fu.CanCastAbility(cosmicHorrorsAbility),
		shriekReady = Fu.CanCastAbility(shriekAbility) and not bot:HasModifier(MASS_MODIFIER),
		mana = bot:GetMana(),
		cost = cost,
	})
	if not readyNow then
		return nil
	end
	local tentacle, radius = TentacleRange(), ImpactRadius()
	local graspRange = eldritchGraspAbility:GetCastRange()
	local delay = cosmicHorrorsAbility:GetCastPoint() + 0.75
	local graspFirst, horrorFirst = nil, nil
	local anchor, anchorKind, anchorHeroes, anchorInfo, anchorMiss = X.BestComboAnchor(graspRange, tentacle)
	if anchor ~= nil then
		local _, _, rooted = BexRules.DensestPoint(Points(anchorHeroes, delay), radius)
		graspFirst = { caught = #anchorHeroes, rooted = rooted }
	elseif anchorMiss ~= nil then
		X.LogAnchorNone(anchorMiss, graspRange, tentacle)
	end
	-- Horror first: the horror spawns on a hit hero and must then be in Grasp range, so the circle is within it
	-- (BexRules.HorrorsSpotCap: at most graspRange - 50 from her).
	local spot = nil
	if not bot._bexHorrorGraspRefused then
		local inReach = {}
		for _, enemy in pairs(nearbyEnemies) do
			if Hittable(enemy) and Fu.IsInRange(bot, enemy, graspRange) then
				inReach[#inReach + 1] = enemy
			end
		end
		local points = Points(inReach, delay)
		local x, y = BexRules.DensestPoint(points, radius)
		if x ~= nil then
			spot = X.HorrorsComboSpot(x, y, graspRange)
			local rooted = CountNear(points, spot, radius)
			horrorFirst = { rooted = rooted, caught = #HittableHeroesNear(spot, tentacle) }
		end
	end
	local variant, caught, rooted = BexRules.ComboPlan({ graspFirst = graspFirst, horrorFirst = horrorFirst })
	if variant == nil then
		return nil
	end
	local close = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), BexRules.COMBO_CLOSE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) and not enemy:HasModifier(LATCH_MODIFIER) then
			close = close + 1
		end
	end
	local toDie = X.ToDie()
	local skip = BexRules.ComboGate({
		hardRetreat = DotaTime() < (bot._hardRetreatUntil or -1),
		toDie = toDie,
		closeHeroes = close,
	})
	if skip ~= nil then
		X.Log(
			"combo-skip",
			5,
			"combo-skip why=%s variant=%s caught=%d toDie=%.1f close=%d hp=%.2f",
			skip,
			variant,
			caught,
			toDie or -1,
			close,
			hpRatio
		)
		return nil
	end
	local graspPlan = variant == "grasp-first"
	return {
		variant = variant,
		anchor = graspPlan and anchor or nil,
		anchorKind = graspPlan and anchorKind or "horror",
		nearSide = graspPlan and anchorInfo.nearSide or nil,
		safe = graspPlan and anchorInfo.safe or nil,
		spot = spot,
		planned = caught,
		plannedRooted = rooted,
	}
end

-- [SHy-BEX] combo variant= anchor= kind= caught= step= at= (seconds since the Grasp) dist= (her distance to the anchor,
-- or to the Horrors spot before a horror-first Grasp).
function X.ComboLog(combo, step, caught)
	local anchor = combo.anchor
	local name, dist = "none", -1
	if Fu.IsValid(anchor) then
		name, dist = Short(anchor), GetUnitToUnitDistance(bot, anchor)
	elseif combo.spot ~= nil then
		name, dist = string.format("%.0f,%.0f", combo.spot.x, combo.spot.y), GetUnitToLocationDistance(bot, combo.spot)
	end
	X.Log(
		"combo-" .. step,
		1,
		"combo variant=%s anchor=%s kind=%s caught=%d step=%s at=%.1f dist=%.0f",
		combo.variant,
		name,
		combo.anchorKind or "-",
		caught,
		step,
		combo.graspAt ~= nil and DotaTime() - combo.graspAt or 0,
		dist
	)
end

-- One think of the combo (from SkillsComplement, or CastHoldTick while she waits under the cast hold). Returns true while
-- it holds Bex's spells (an order went out, or a step waits).
function X.RunCombo()
	local combo = bot._bexCombo
	if combo == nil then
		local plan = X.PlanCombo()
		if plan == nil then
			return false
		end
		combo = plan
		combo.start = DotaTime()
		combo.step = plan.variant == "grasp-first" and "grasp" or "horrors"
		combo.caught, combo.rooted, combo.caughtUnits = 0, 0, {}
		combo.minEnemyDist = math.huge
		bot._bexCombo = combo
	end
	if combo.step == "channel" or combo.step == "done" then
		return combo.step == "channel"
	end
	if context.isRetreating and combo.step ~= "shriek" then
		X.EndCombo("retreat")
		return false
	end
	-- Waiting for the pull with heroes on her: leave (the hold keeps the retreat mode off).
	if (combo.graspAt ~= nil or combo.held) and Fu.GetHP(bot) < 0.35 and bot:WasRecentlyDamagedByAnyHero(1.0) then
		X.EndCombo("hurt")
		return false
	end
	if Fu.CanNotUseAbility(bot) then
		return true
	end
	if combo.variant == "grasp-first" then
		return X.RunGraspFirst(combo, DotaTime())
	end
	return X.RunHorrorFirst(combo, DotaTime())
end

-- Grasp first: grasp -> back (she walks to the wait spot) -> horrors (at horrorsAt) -> shriek (at shriekAt) -> channel.
function X.RunGraspFirst(combo, now)
	if combo.step == "grasp" then
		if combo.issuedAt == nil then
			local target = combo.anchor
			if not Fu.IsValid(target) or not Fu.CanCastAbility(eldritchGraspAbility) then
				X.EndCombo("grasp-lost")
				return false
			end
			combo.issuedAt = now
			X.ComboLog(combo, "grasp", #HittableHeroesNear(target:GetLocation(), TentacleRange()))
			bot:Action_UseAbilityOnEntity(eldritchGraspAbility, target)
			X.Lock(eldritchGraspAbility, 0)
			return true
		end
		if eldritchGraspAbility:GetCooldownTimeRemaining() > 0 then
			if combo.anchorKind == "horror" and not bot._bexHorrorGraspOk then
				bot._bexHorrorGraspOk = true
				X.Log(
					"grasp-horror",
					60,
					"grasp-horror-ok cd=%.1f variant=grasp-first",
					eldritchGraspAbility:GetCooldownTimeRemaining()
				)
			end
			combo.graspAt, combo.issuedAt = combo.issuedAt, nil
			local anchorLoc = combo.anchor:GetLocation()
			local farthest = 0
			for _, enemy in ipairs(HittableHeroesNear(anchorLoc, TentacleRange())) do
				farthest = math.max(farthest, GetUnitToLocationDistance(enemy, anchorLoc))
			end
			combo.backDist = X.ComboBackDist()
			combo.horrorsAt, combo.shriekAt, combo.pullAt = BexRules.ComboTiming({
				pullDelay = PullDelay(),
				pullFrom = farthest,
				pullSpeed = PullSpeed(),
				pullTo = PullTo(),
				horrorsLand = cosmicHorrorsAbility:GetCastPoint() + 0.75,
				shriekCastPoint = shriekAbility:GetCastPoint(),
				dist = combo.backDist + PullTo(),
				wait = HOLD_WAIT,
			})
			combo.step = "back"
			X.ComboBack(combo, now)
			X.ComboLog(combo, "back", #HeroesWith(LATCH_MODIFIER))
			return true
		end
		if now - combo.issuedAt > 1.0 then
			-- A building or other unit the game refused twice is not asked again. Buildings are valid targets
			-- (AbilityUnitTargetType includes DOTA_UNIT_TARGET_BUILDING, npc_dota_hero_bex.txt client 7029), and a
			-- valid anchor can still be refused once (game 132: tower2_mid refused at 2408, taken at 2681; a creep
			-- refused at 3383), so one refusal is no verdict on the unit.
			if (combo.anchorKind == "building" or combo.anchorKind == "unit") and Fu.IsValid(combo.anchor) then
				local name = combo.anchor:GetUnitName() or "-"
				bot._bexAnchorRefused = bot._bexAnchorRefused or {}
				bot._bexAnchorRefused[name] = (bot._bexAnchorRefused[name] or 0) + 1
				X.Log(
					"combo-anchor-refused",
					5,
					"combo-anchor-refused kind=%s name=%s n=%d",
					combo.anchorKind,
					name,
					bot._bexAnchorRefused[name]
				)
			elseif combo.anchorKind == "horror" and Fu.IsValid(combo.anchor) and not bot._bexHorrorGraspOk then
				bot._bexHorrorGraspRefused = true
				X.Log("grasp-horror", 60, "grasp-horror-refused cd=0 (1.0s after the order) variant=grasp-first")
			end
			X.EndCombo("grasp-failed")
			return false
		end
		return true
	end
	if not Fu.IsValid(combo.anchor) then
		X.EndCombo("anchor-lost")
		return false
	end
	local at = now - combo.graspAt
	-- Every latch snapped (or never showed): no pull is coming.
	if at >= 0.6 and combo.step ~= "shriek" and #HeroesWith(LATCH_MODIFIER) == 0 then
		X.EndCombo("no-latch")
		return false
	end
	X.ComboBack(combo, now)
	if combo.step == "back" then
		if at < combo.horrorsAt then
			return true
		end
		combo.step = "horrors"
	end
	if combo.step == "horrors" then
		if combo.issuedAt == nil then
			if X.OrderLocked() then
				return true
			end
			if not Fu.CanCastAbility(cosmicHorrorsAbility) then
				X.EndCombo("horrors-lost")
				return false
			end
			-- At the anchor (the clump lands within 150 of it), as far as the cast range lets it go.
			local wanted = combo.anchor:GetLocation()
			local horrorsRange, horrorsRadius = X.HorrorsRangeRadius()
			local reachMax = BexRules.HorrorsReachMax(horrorsRange, horrorsRadius)
			local reach = GetUnitToLocationDistance(bot, wanted)
			if BexRules.HorrorsHold(reach, reachMax) then
				X.LogHorrorsHold(reach, reachMax)
				return true
			end
			local spot = X.ClampToRange(wanted, horrorsRange - BexRules.HORRORS_AIM_INSET)
			combo.issuedAt = now
			X.ComboLog(combo, "horrors", #HeroesWith(LATCH_MODIFIER))
			bot:Action_UseAbilityOnLocation(cosmicHorrorsAbility, spot)
			X.Lock(cosmicHorrorsAbility, cosmicHorrorsAbility:GetCastPoint())
			X.NoteRoot(spot)
			return true
		end
		if cosmicHorrorsAbility:GetCooldownTimeRemaining() > 0 then
			combo.issuedAt = nil
			combo.step = "shriek"
			return true
		end
		if now - combo.issuedAt > 1.0 then
			X.EndCombo("horrors-failed")
			return false
		end
		return true
	end
	if combo.step == "shriek" then
		if at < combo.shriekAt or X.OrderLocked() then
			return true
		end
		if not Fu.CanCastAbility(shriekAbility) then
			X.EndCombo("shriek-lost")
			return false
		end
		X.ComboLog(combo, "shriek", #HeroesWith(LATCH_MODIFIER))
		combo.step = "channel"
		X.CastShriek(combo.anchor:GetLocation(), "combo")
		return true
	end
	return false
end

-- While she waits for the pull: the cast hold (renewed 0.6s at a time, so the modes leave her be) and a walk to the wait
-- spot, every 0.25s, never over a spell's cast point or a Shriek order waiting for its hold.
function X.ComboBack(combo, now)
	local anchorLoc = combo.anchor:GetLocation()
	local latched = HeroesWith(LATCH_MODIFIER)
	if #latched == 0 then
		latched = HittableHeroesNear(anchorLoc, TentacleRange())
	end
	combo.backSpot = X.ComboBackSpot(anchorLoc, latched, combo.backDist or X.ComboBackDist())
	bot._castHoldUntil = math.max(bot._castHoldUntil or now, now + 0.6)
	bot._bexHoldWantAt = now
	if
		combo.issuedAt == nil
		and bot._bexPending == nil
		and not X.OrderLocked()
		and GetUnitToLocationDistance(bot, combo.backSpot) > 50
		and now >= (bot._bexComboMoveAt or -1)
	then
		bot._bexComboMoveAt = now + 0.25
		bot:Action_MoveToLocation(combo.backSpot)
	end
end

-- The horror-first walk's cast hold (renewed 0.6s at a time, as X.ComboBack's): on while she walks to a horror, off
-- (dropped, unless a Shriek or a Mass holds her) when the Grasp step gives up.
function X.ComboHold(combo, on)
	local now = DotaTime()
	if on then
		combo.held = true
		bot._castHoldUntil = math.max(bot._castHoldUntil or now, now + 0.6)
		bot._bexHoldWantAt = now
		return
	end
	if combo.held and bot._bexShriek == nil and bot._bexPending == nil and not bot:HasModifier(MASS_MODIFIER) then
		X.ReleaseHold()
	end
	combo.held = nil
end

-- Horror first: horrors -> grasp (on a horror that spawned, walking into Grasp range of it if needed) -> shriek (at the
-- rooted heroes) -> channel.
function X.RunHorrorFirst(combo, now)
	local graspRange = eldritchGraspAbility:GetCastRange()
	if combo.step == "horrors" then
		if combo.issuedAt == nil then
			local delay = cosmicHorrorsAbility:GetCastPoint() + 0.75
			local group = HittableHeroesNear(combo.spot or bot:GetLocation(), 600)
			local points = Points(group, delay)
			local x, y = BexRules.DensestPoint(points, ImpactRadius())
			if x == nil or not Fu.CanCastAbility(cosmicHorrorsAbility) then
				X.EndCombo("horrors-lost")
				return false
			end
			-- Within Grasp range of her (live game 132), and still on a hero.
			local spot = X.HorrorsComboSpot(x, y, graspRange)
			if CountNear(points, spot, ImpactRadius()) == 0 then
				X.Log("combo-spot-far", 5, "combo variant=%s spot-far step=horrors grasp=%d", combo.variant, graspRange)
				X.EndCombo("spot-far")
				return false
			end
			combo.spot, combo.issuedAt = spot, now
			X.ComboLog(combo, "horrors", #HittableHeroesNear(spot, ImpactRadius()))
			bot:Action_UseAbilityOnLocation(cosmicHorrorsAbility, spot)
			X.Lock(cosmicHorrorsAbility, cosmicHorrorsAbility:GetCastPoint())
			X.NoteRoot(spot)
			return true
		end
		if cosmicHorrorsAbility:GetCooldownTimeRemaining() > 0 then
			-- The glob lands projectile_travel_time 0.75 after the cast.
			combo.landAt = now + 0.75
			combo.issuedAt = nil
			combo.step, combo.stepAt = "grasp", now
			return true
		end
		if now - combo.issuedAt > 1.0 then
			X.EndCombo("horrors-failed")
			return false
		end
		return true
	end
	if combo.step == "grasp" then
		if combo.issuedAt == nil then
			-- Around the Horrors spot, not around her: a horror is ejected up to 550 from the hit hero (live game 132).
			local target = HorrorNear(combo.spot or bot:GetLocation(), HorrorSearch())
			local verdict = BexRules.HorrorGraspStep({
				dist = target ~= nil and GetUnitToUnitDistance(bot, target) or nil,
				graspRange = graspRange,
				elapsed = now - (combo.stepAt or combo.start),
				rooted = math.max(combo.rooted or 0, #HeroesWith(ROOT_MODIFIER)),
			})
			if verdict == "wait" then
				return true
			end
			if verdict ~= "walk" and verdict ~= "cast" then
				-- Nobody hit (missed), no horror came up (none: or the horrors are not in the allied list), or it is out
				-- of her reach (far): the Shriek, if one is rooted.
				X.Log("combo-no-horror", 5, "combo variant=%s no-horror step=grasp why=%s", combo.variant, verdict)
				X.LogHorrorScan(combo, verdict, target)
				X.ComboHold(combo, false)
				combo.step, combo.stepAt = "shriek", now
				return true
			end
			if verdict == "walk" then
				-- Walk into Grasp range of it, under the cast hold so the modes do not turn her away.
				X.ComboHold(combo, true)
				if not X.OrderLocked() and now >= (bot._bexComboMoveAt or -1) then
					bot._bexComboMoveAt = now + 0.25
					if not combo.walked then
						combo.walked = true
						X.Log(
							"combo-horror-walk",
							3,
							"combo variant=%s horror-walk dist=%.0f grasp=%d",
							combo.variant,
							GetUnitToUnitDistance(bot, target),
							graspRange
						)
					end
					bot:Action_MoveToLocation(target:GetLocation())
				end
				return true
			end
			if X.OrderLocked() then
				return true
			end
			if not Fu.CanCastAbility(eldritchGraspAbility) then
				X.EndCombo("grasp-lost")
				return false
			end
			combo.anchor, combo.issuedAt = target, now
			X.ComboLog(combo, "grasp", #HittableHeroesNear(target:GetLocation(), TentacleRange()))
			bot:Action_UseAbilityOnEntity(eldritchGraspAbility, target)
			X.Lock(eldritchGraspAbility, 0)
			return true
		end
		if eldritchGraspAbility:GetCooldownTimeRemaining() > 0 then
			if not bot._bexHorrorGraspOk then
				bot._bexHorrorGraspOk = true
				X.Log("grasp-horror", 60, "grasp-horror-ok cd=%.1f", eldritchGraspAbility:GetCooldownTimeRemaining())
			end
			combo.graspAt, combo.issuedAt = combo.issuedAt, nil
			combo.step, combo.stepAt = "shriek", now
			return X.RunHorrorFirst(combo, now)
		end
		if now - combo.issuedAt > 1.0 then
			bot._bexHorrorGraspRefused = true
			X.Log("grasp-horror", 60, "grasp-horror-refused cd=0 (1.0s after the order)")
			combo.issuedAt = nil
			combo.step, combo.stepAt = "shriek", now
		end
		return true
	end
	if combo.step == "shriek" then
		if combo.landAt ~= nil and now < combo.landAt and #HeroesWith(ROOT_MODIFIER) == 0 then
			return true
		end
		local group = HeroesWith(ROOT_MODIFIER)
		if #group == 0 then
			group = HeroesWith(LATCH_MODIFIER)
		end
		local length = X.ShriekLength()
		local inReach = {}
		for _, enemy in ipairs(group) do
			if Hittable(enemy) and Fu.IsInRange(bot, enemy, length) then
				inReach[#inReach + 1] = enemy
			end
		end
		local origin = bot:GetLocation()
		local ax, ay, count = BexRules.ShriekAim(origin.x, origin.y, Points(inReach), length, 30)
		if ax == nil then
			-- Nobody rooted or grabbed (game 130 fix: no Shriek at free heroes).
			X.Log("shriek-skip", 3, "shriek-skip why=no-root shriek=combo variant=%s", combo.variant)
			X.EndCombo("no-root")
			return false
		end
		if not Fu.CanCastAbility(shriekAbility) then
			X.EndCombo("shriek-lost")
			return false
		end
		X.ComboLog(combo, "shriek", count)
		combo.step = "channel"
		X.CastShriek(Vector(ax, ay, origin.z), "combo")
		return true
	end
	return false
end

-- The combo waits under its cast hold (CastHoldTick runs it instead of SkillsComplement).
function X.ComboWaiting()
	local combo = bot._bexCombo
	if combo == nil or bot._bexShriek ~= nil then
		return false
	end
	-- The horror-first walk to a horror (live game 132) and the steps right after it.
	if combo.variant == "horror-first" then
		return combo.held == true and (combo.step == "grasp" or combo.step == "shriek")
	end
	return combo.graspAt ~= nil
		and combo.variant == "grasp-first"
		and (combo.step == "back" or combo.step == "horrors" or combo.step == "shriek")
end

-- The cast-decision state, read again (CastHoldTick: SkillsComplement does not run under the hold).
function X.RefreshContext()
	context = AbilityContext.Build(bot)
	hpRatio = context.hp
	botTarget = context.target
	nearbyEnemies = context.enemies
	nearbyAllies = context.allies
end

-- Every think, channelling or not: counts the grabbed and rooted heroes and her closest enemy hero, and ends the combo
-- once the Shriek is over (or the combo stalled). The end waits for the pull (0.4s past it) so pulled= can be read.
function X.TrackCombo()
	local combo = bot._bexCombo
	if combo == nil then
		return
	end
	local now = DotaTime()
	local latched, rooted = HeroesWith(LATCH_MODIFIER), HeroesWith(ROOT_MODIFIER)
	for _, enemy in ipairs(latched) do
		combo.caughtUnits[enemy] = true
	end
	combo.caught = math.max(combo.caught, #latched)
	combo.rooted = math.max(combo.rooted, #rooted)
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			combo.minEnemyDist = math.min(combo.minEnemyDist or math.huge, GetUnitToUnitDistance(bot, enemy))
		end
	end
	if combo.step == "done" then
		local pullRead = combo.pullAt ~= nil and combo.pullAt + 0.4 or 3.6
		if combo.graspAt == nil or now - combo.graspAt >= pullRead then
			X.LogComboEnd(combo)
		end
		return
	end
	if combo.shriekDone then
		combo.step = "done"
		return
	end
	if combo.step == "channel" and bot._bexShriek == nil and bot._bexPending == nil then
		combo.step = "done"
		return
	end
	if now - combo.start > 9 then
		X.EndCombo("timeout")
	end
end

function X.EndCombo(how)
	local combo = bot._bexCombo
	if combo == nil then
		return
	end
	combo.how = how
	combo.step = "done"
	-- The wait's hold goes with it (a Shriek's own hold stays until the Shriek ends).
	if bot._bexShriek == nil and bot._bexPending == nil and not bot:HasModifier(MASS_MODIFIER) then
		X.ReleaseHold()
	end
end

-- pulled: the grabbed heroes now within 300 of the anchor (tentacle_pull_to_range 150); -1 without a Grasp or anchor.
-- minEnemyDist: her closest enemy hero during the combo (-1 when none was seen).
function X.LogComboEnd(combo)
	bot._bexCombo = nil
	local pulled = -1
	if combo.graspAt ~= nil and Fu.IsValid(combo.anchor) then
		pulled = 0
		for enemy in pairs(combo.caughtUnits) do
			if Fu.IsValidHero(enemy) and GetUnitToUnitDistance(enemy, combo.anchor) <= 300 then
				pulled = pulled + 1
			end
		end
	end
	local minDist = combo.minEnemyDist or math.huge
	X.Log(
		"combo-end",
		1,
		"combo-end variant=%s caught=%d rooted=%d shriekHits=%d pulled=%d planned=%d how=%s secs=%.1f minEnemyDist=%.0f kind=%s",
		combo.variant,
		combo.caught,
		combo.rooted,
		combo.shriekHits or 0,
		pulled,
		combo.planned or 0,
		combo.how or "shriek",
		DotaTime() - combo.start,
		minDist < math.huge and minDist or -1,
		combo.anchorKind or "-"
	)
end

-- The Howling Mass: when it ends, how far Bex moved in it (does the bot steer the ball with move orders? unverified).
-- A Mass that never came up 1.5s after the order (AbilityCastPoint 1.0) is howling-mass-missed with the HP at the
-- order (castHp), whether she was stunned, silenced or hexed in the cast point, and secs (game 126: a Mass ordered
-- just before she died was logged at her respawn 33s later, with her full respawn HP; secs shows such a late line).
-- The spells the game took in this Mass (howling-mass-end casts=), "-" for none.
function X.MassCastList()
	local casts = bot._bexMassCasts
	if casts == nil or #casts.list == 0 then
		return "-"
	end
	return table.concat(casts.list, ",")
end

-- A death since the Mass order: the death count went up, or no think ran for 3s or more while it was up.
function X.DiedSince(state)
	local okDeaths, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	if okDeaths and deaths ~= nil and state.deaths ~= nil and deaths > state.deaths then
		return true
	end
	return state.aliveAt ~= nil and DotaTime() - state.aliveAt >= 3
end

function X.TrackMass()
	local state = bot._bexMass
	if state == nil then
		return
	end
	local now = DotaTime()
	if bot:HasModifier(MASS_MODIFIER) then
		if not state.up then
			state.up, state.upAt = true, now
			if bot._bexShriek == nil and not X.MassBlinkBusy() then
				X.ReleaseHold()
			end
		end
		state.aliveAt, state.lastLoc, state.lastHp = now, bot:GetLocation(), Fu.GetHP(bot)
		X.TrackBarrier(state, now)
		pcall(X.MassItemsProbe, state, now)
		return
	end
	-- She died in the Mass: no think of hers runs while she is dead, so this prints at the respawn, stamped with the
	-- last think she was alive in (as [SHy-DEATH] is). Live game 2026-12-12: howling-mass-end secs=44.5 and 43.2 at
	-- the respawns after deaths at t=1057 and t=1350.
	if state.up and X.DiedSince(state) then
		bot._bexMass = nil
		X.ReleaseHold()
		pcall(
			print,
			string.format(
				"[SHy-BEX] t=%.0f bex howling-mass-end how=died secs=%.1f moved=%.0f why=%s hp=%.2f casts=%s respawned=%.0f up=true",
				state.aliveAt or state.start,
				(state.aliveAt or state.start) - state.start,
				state.lastLoc and Fu.GetLocationToLocationDistance(state.lastLoc, state.loc) or 0,
				state.why,
				state.lastHp or -1,
				X.MassCastList(),
				now
			)
		)
		return
	end
	if not state.up then
		if bot:IsStunned() or bot:IsSilenced() or bot:IsHexed() then
			state.disabled = true
		end
		X.NoteMassWait(state, now)
		if now - state.start < 1.5 then
			return
		end
		bot._bexMass = nil
		if bot._bexShriek == nil then
			X.ReleaseHold()
		end
		if X.DiedSince(state) or now - state.start > 3.0 then
			-- No think of hers ran for seconds after the order: she died in the 1.0s cast point (game 126, t=1494; game
			-- 130: three orders at HP 0.10 / 0.39 / 0.26 printed howling-mass-lost at the respawn). A Mass death: the
			-- how=died line, stamped with the order time, up=false.
			pcall(
				print,
				string.format(
					"[SHy-BEX] t=%.0f bex howling-mass-end how=died secs=0.0 moved=0 why=%s hp=%.2f casts=- respawned=%.0f up=false",
					state.start,
					state.why,
					state.castHp or -1,
					now
				)
			)
			return
		end
		if state.blink ~= nil then
			X.MassBlinkLog("fail", bot:GetLocation(), 0, 0, -1, "no-mass")
		end
		X.Log(
			"mass-end",
			1,
			"howling-mass-missed why=%s castHp=%.2f secs=%.1f disabled=%s mode=%d phase=%s thinks=%d gap=%.1f reads=%d moved=%.0f far=%.0f hp=%.2f cd=%.1f modes=%s",
			state.why,
			state.castHp or -1,
			now - state.start,
			tostring(state.disabled == true),
			bot:GetActiveMode(),
			state.phaseAt ~= nil and string.format("%.1f", state.phaseAt - state.start) or "-",
			state.thinks or 0,
			state.gap or 0,
			state.reads or 0,
			GetUnitToLocationDistance(bot, state.loc),
			state.far or 0,
			Fu.GetHP(bot),
			howlingMassAbility:GetCooldownTimeRemaining(),
			state.modes or "-"
		)
		return
	end
	bot._bexMass = nil
	X.Log(
		"mass-end",
		1,
		"howling-mass-end how=ended secs=%.1f moved=%.0f why=%s hp=%.2f casts=%s",
		now - state.start,
		GetUnitToLocationDistance(bot, state.loc),
		state.why,
		Fu.GetHP(bot),
		X.MassCastList()
	)
end

-- The barrier of this Mass, inferred from her HP (BexRules.BarrierGone): gone once her HP fell BARRIER_DROP below the
-- most she had since the Mass came up; it stays gone for the Mass. [SHy-BEX] howling-mass-barrier once, when it goes.
function X.TrackBarrier(state, now)
	local hp = state.lastHp
	state.peakHp = math.max(state.peakHp or hp, hp)
	if state.barrierGone or not BexRules.BarrierGone(hp, state.peakHp) then
		return
	end
	state.barrierGone = true
	X.Log(
		"mass-barrier",
		1,
		"howling-mass-barrier gone=yes secs=%.1f hp=%.2f peak=%.2f hurt=%s why=%s",
		now - (state.upAt or state.start),
		hp,
		state.peakHp,
		tostring(bot:WasRecentlyDamagedByAnyHero(1.5)),
		state.why
	)
end

-- The Mass cast point, for howling-mass-missed. Game 132, t=1755: the Mass order went out with the outpost hold active
-- (held=true) and the cast hold on, and the modifier never showed; she was about 1800 from the group spot 2.2s later,
-- not 1375 as at the order, so something moved her. Which mode was active in between is not known: [SHy-FLIP] samples
-- after the hold check of the item think, so it saw only outpost at 1755 and defend at 1757. The hero script did not
-- run in between either (the missed line came at 2.2s, not 1.5s). So two samplers: every hero-script think
-- (X.NoteMassWait from X.TrackMass: thinks=, gap=) and every desire read of the outpost mode, which goes on under the
-- hold (X.SampleMassWait through bot._bexMassSample: reads=). Both record phase= (the last sample in the cast phase,
-- seconds after the order), far= (the farthest she was from where she ordered it) and modes= (the active modes in order).
function X.SampleMassWait(fromThink)
	local state = bot._bexMass
	if state == nil or state.up then
		return
	end
	local now = DotaTime()
	if not fromThink then
		state.reads = (state.reads or 0) + 1
	end
	local okPhase, inPhase = pcall(howlingMassAbility.IsInAbilityPhase, howlingMassAbility)
	if (okPhase and inPhase) or bot:IsCastingAbility() then
		state.phaseAt = now
	end
	if state.loc ~= nil then
		state.far = math.max(state.far or 0, GetUnitToLocationDistance(bot, state.loc))
	end
	local mode = bot:GetActiveMode()
	if mode ~= state.lastMode then
		state.lastMode = mode
		state.modes = (state.modes ~= nil and state.modes .. ">" or "") .. tostring(mode)
	end
end

function X.NoteMassWait(state, now)
	state.gap = math.max(state.gap or 0, now - (state.seenAt or state.start))
	state.seenAt, state.thinks = now, (state.thinks or 0) + 1
	X.SampleMassWait(true)
end

-- The mass-blink opener (maintainer, live game 131: "dagger may be suitable if she need to cast 1s ulti from outside
-- team fight then dagger to jump into enemy group"; rules and game data in BexRules.MassBlinkPlan). The Mass goes out
-- where she stands, 700-1400 from a group of two or more and out of their reach; 1.5s after the order (cast point 1.0 +
-- transform 0.5) she blinks to the group's middle, then Engorge, Grasp and Horrors run as in any Mass (X.MassTick).
-- Whether an item order works in the Mass is unverified (game 131's mass-items probe read the items castable, but
-- none was used): mass-blink-result moved= answers it. A blink order that was not taken (no move, no cooldown) is tried
-- once more 0.5s later (as a refused spell in the Mass, X.MassCasts); a second refusal, or a spent Blink that did not move
-- her, turns the opener off for the rest of the game (bot._bexMassNoItems). Upgraded blinks count (items.txt: Overwhelming
-- and Swift blink_range 1200, Arcane 1400; blink_damage_cooldown 3.0 on all).
-- [SHy-BEX] mass-blink step=cast|blink|fail|skip at= dist= heroes= blinkCd= why=; mass-blink-result moved= ok=.
local BLINK_ITEMS = {
	item_blink = true,
	item_overwhelming_blink = true,
	item_swift_blink = true,
	item_arcane_blink = true,
}

-- Her Blink Dagger (or an upgraded one) in slots 0-5, or nil.
function X.BlinkItem()
	for slot = 0, 5 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and BLINK_ITEMS[item:GetName()] then
			return item
		end
	end
	return nil
end

function X.MassBlinkLog(step, at, dist, heroes, blinkCd, why)
	X.Log(
		"mass-blink-" .. step,
		step == "skip" and 10 or 0,
		"mass-blink step=%s at=%.0f,%.0f dist=%.0f heroes=%d blinkCd=%.1f why=%s",
		step,
		at.x,
		at.y,
		dist,
		heroes,
		blinkCd,
		why
	)
end

-- Whether the opener applies now at the enemy group (X.UpdateGroup). Returns ok, why ("ally" / "fight", or why not)
-- and our heroes near the group. Nothing is read without a Blink: most of the game she has none.
function X.MassBlinkCheck(group, hardRetreat)
	local item = X.BlinkItem()
	if item == nil then
		return false, "no-blink", 0
	end
	local spot = group.x ~= nil and Vector(group.x, group.y, bot:GetLocation().z) or nil
	local allies = 0
	if spot ~= nil then
		for _, ally in pairs(Fu.GetAlliesNearLoc(spot, BexRules.MASS_BLINK_ALLY) or {}) do
			if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
				allies = allies + 1
			end
		end
	end
	-- The fight read (Fu.WeAreStronger) only when no ally is there: it walks every unit.
	local stronger = false
	if allies == 0 and spot ~= nil and group.heroes >= BexRules.MASS_BLINK_HEROES then
		local okStrong, strong = pcall(Fu.WeAreStronger, bot, BexRules.MASS_BLINK_MAX + 200)
		stronger = okStrong and strong == true
	end
	local ok, why = BexRules.MassBlinkPlan({
		massReady = Fu.CanCastAbility(howlingMassAbility),
		blinkReady = item:IsFullyCastable(),
		noItemsInMass = bot._bexMassNoItems == true,
		mana = bot:GetMana(),
		massCost = howlingMassAbility:GetManaCost(),
		heroes = group.heroes,
		dist = group.dist,
		outsideReach = X.OutsideReach(),
		alliesAtGroup = allies,
		stronger = stronger,
		hp = hpRatio,
		retreating = context.isRetreating,
		hardRetreat = hardRetreat,
		gate = group.gate,
	})
	-- A near miss with both ready says why (a group of two or more within reach of the opener).
	if
		not ok
		and spot ~= nil
		and why ~= "no-blink"
		and why ~= "no-mass"
		and why ~= "no-item-in-mass"
		and group.heroes >= BexRules.MASS_BLINK_HEROES
		and group.dist <= BexRules.MASS_BLINK_MAX + 300
	then
		X.MassBlinkLog("skip", spot, group.dist, group.heroes, item:GetCooldownTimeRemaining(), why)
	end
	return ok, why, allies
end

-- The opener is on its way: the Mass order waits in the hold, or its blink is not out and measured yet.
function X.MassBlinkBusy()
	local pending = bot._bexPending
	if pending ~= nil and pending.why == "mass-blink" then
		return true
	end
	local state = bot._bexMass
	return state ~= nil and state.blink ~= nil and state.blink.phase ~= "done"
end

-- At the Mass order (X.FireMass): the opener's state on the Mass, the cast line, and the hold until the blink is out.
function X.MassBlinkCast(state, ctx, now)
	local group = bot._bexGroup or {}
	state.blink = { phase = "wait", why = ctx.blinkWhy or "-" }
	local spot = group.x ~= nil and Vector(group.x, group.y, 0) or bot:GetLocation()
	local item = X.BlinkItem()
	X.MassBlinkLog(
		"cast",
		spot,
		math.min(group.dist or 0, 99999),
		group.heroes or 0,
		item ~= nil and item:GetCooldownTimeRemaining() or -1,
		state.blink.why
	)
	bot._castHoldUntil = now + BexRules.MASS_CAST_POINT + BexRules.MASS_TRANSFORM + 0.6
end

-- Every think of the Mass, before its other orders (X.MassTick). Returns true while the opener holds the orders: up to
-- the blink (cast point + transform after the order, BexRules.MassBlinkDue), and MASS_BLINK_CHECK after it, when
-- mass-blink-result says how far she went.
function X.MassBlinkTick()
	local state = bot._bexMass
	local plan = state ~= nil and state.blink or nil
	if plan == nil or plan.phase == "done" then
		return false
	end
	local now = DotaTime()
	if plan.phase == "wait" then
		local due = BexRules.MassBlinkDue({
			now = now,
			orderAt = state.start,
			upAt = state.upAt,
			castPoint = howlingMassAbility:GetCastPoint(),
			transform = howlingMassAbility:GetSpecialValueFloat("transform_duration"),
			massUp = true,
		})
		if due == "wait" then
			bot._castHoldUntil = math.max(bot._castHoldUntil or now, now + 0.3)
			return true
		end
		return X.MassBlinkFire(plan, now)
	end
	if now - plan.at < BexRules.MASS_BLINK_CHECK then
		bot._castHoldUntil = math.max(bot._castHoldUntil or now, now + 0.3)
		return true
	end
	plan.phase = "done"
	local moved = GetUnitToLocationDistance(bot, plan.from)
	local blinkCd = (plan.item ~= nil and not plan.item:IsNull()) and plan.item:GetCooldownTimeRemaining() or -1
	local ok, verdict = BexRules.MassBlinkResult(moved, blinkCd)
	plan.tries = (plan.tries or 0) + 1
	X.Log(
		"mass-blink-result",
		0,
		"mass-blink-result moved=%.0f ok=%s verdict=%s try=%d blinkCd=%.1f toSpot=%.0f aimed=%.0f secs=%.2f",
		moved,
		tostring(ok),
		verdict,
		plan.tries,
		blinkCd,
		GetUnitToLocationDistance(bot, plan.spot),
		plan.length,
		now - plan.at
	)
	if verdict == "refused" and plan.tries < 2 then
		-- One refusal is no answer (the transform may still have been running): once more now.
		return X.MassBlinkFire(plan, now)
	end
	if verdict == "refused" or verdict == "no-move" then
		-- No more mass-blink this game.
		bot._bexMassNoItems = true
		X.MassBlinkLog("fail", bot:GetLocation(), moved, plan.heroes, blinkCd, "no-item-in-mass")
	end
	return false
end

-- The blink, at the group's middle read again now, clamped inside blink_range. A Blink on cooldown (a hero hit her in
-- the 1.5s: blink_damage_cooldown 3.0), no group, a spot she already stands on, or unpassable ground: a fail line, and
-- the Mass goes on without it (these say nothing about items in the Mass).
function X.MassBlinkFire(plan, now)
	local item = X.BlinkItem()
	local blinkCd = item ~= nil and item:GetCooldownTimeRemaining() or -1
	local group = X.UpdateGroup()
	local here = bot:GetLocation()
	local fail, spot, length = nil, here, 0
	if item == nil then
		fail = "no-blink"
	elseif not item:IsFullyCastable() then
		fail = "blink-cd"
	elseif group.x == nil or group.heroes < 1 then
		fail = "no-group"
	else
		local x, y
		x, y, length = BexRules.MassBlinkSpot(here.x, here.y, group.x, group.y)
		spot = Vector(x, y, here.z)
		if length < BexRules.MASS_BLINK_MOVED then
			fail = "close"
		elseif not IsLocationPassable(spot) then
			fail = "impassable"
		end
	end
	if fail ~= nil then
		plan.phase = "done"
		X.MassBlinkLog("fail", spot, length, group.heroes, blinkCd, fail)
		return false
	end
	plan.phase, plan.at, plan.from, plan.item, plan.spot, plan.length, plan.heroes =
		"blinked", now, here, item, spot, length, group.heroes
	X.MassBlinkLog("blink", spot, length, group.heroes, blinkCd, plan.why)
	X.NoteShriekOrder("blink")
	bot:Action_UseAbilityOnLocation(item, spot)
	bot._castHoldUntil = math.max(bot._castHoldUntil or now, now + BexRules.MASS_BLINK_CHECK + 0.1)
	return true
end

-- Items in The Howling Mass (diagnostic; the maintainer asked 2026-12-13: "do bex use items and skills when in ulti
-- form?"). The tooltip says her abilities can be cast in the Mass; nothing in the game files says whether items can.
-- Once per Mass, 1s after the modifier shows: mass-items <item>=castable|cd|no for the active items in slots 0-5 and
-- the neutral slot (16), muted=, and hold= (the cast hold, bot._castHoldUntil: the item think,
-- ability_item_usage_generic.lua, issues no item order while it is on, and the steer renews it every think). No line
-- for an item used in the Mass: item orders have no shared hook, and a cooldown that starts is no proof (Blink goes on
-- cooldown when a hero damages her).
local MASS_ITEM_SLOTS = { 0, 1, 2, 3, 4, 5, 16 }
function X.MassItemsProbe(state, now)
	if state.itemsLogged or now - (state.upAt or now) < 1.0 then
		return
	end
	state.itemsLogged = true
	local list = {}
	for _, slot in ipairs(MASS_ITEM_SLOTS) do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and not item:IsPassive() then
			local name = string.gsub(item:GetName(), "^item_", "")
			local cd = item:GetCooldownTimeRemaining()
			local status = "no"
			if item:IsFullyCastable() then
				status = "castable"
			elseif cd > 0 then
				status = "cd"
			end
			list[#list + 1] = name .. "=" .. status
		end
	end
	local muted = "unknown"
	if bot.IsMuted ~= nil then
		muted = tostring(bot:IsMuted())
	end
	X.Log(
		"mass-items",
		0,
		"mass-items %s muted=%s hold=%s why=%s",
		#list > 0 and table.concat(list, ",") or "-",
		muted,
		(bot._castHoldUntil ~= nil and now < bot._castHoldUntil) and "on" or "off",
		tostring(state.why)
	)
end

-- Black King Bar in The Howling Mass (maintainer, live game on 38657b6, 59:20: "bex did not cast bkb when silenced").
-- Bex was in the Mass from t=3549 (mass-items black_king_bar=castable hold=on), Muerta's The Calling from t=3557
-- (its revenants silence, npc_dota_hero_muerta.txt), and she died at t=3561. The item think's BKB rule
-- (ability_item_usage_generic.lua, 解沉默 / 解缠绕) never ran: the steer renews the cast hold every think, and the item
-- think gives no item order at all under it; and outside the hold her mode is the outpost hold (26), which the rule
-- does not count as fighting. Items do work in the Mass (that game: mass-blink-result moved=1074 ok=true). So the Mass
-- casts it itself, with the generic rule's conditions: silenced with two or more enemy heroes within 600, or rooted
-- with an enemy hero within 1300 (not while her Mass Shriek runs: a root does not stop it, and an order may). Not
-- under Doom (BKB does not remove it), not when magic immune already. [SHy-ITEM] bkb why=silenced|rooted mode= enemies=
-- hp= mass=yes, and bkb-result immune=yes|no 0.5s later.
function X.MassBkb()
	local now = DotaTime()
	local probe = bot._bexBkbProbe
	if probe ~= nil and now - probe.at >= 0.5 then
		bot._bexBkbProbe = nil
		if not bot:IsMagicImmune() then
			-- Not taken (or dispelled at once): after two such orders, none for 30s.
			bot._bexBkbFails = (bot._bexBkbFails or 0) + 1
			bot._bexBkbFailAt = now
		end
		if now - probe.at <= 3 then
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f bex bkb-result immune=%s why=%s cd=%.1f",
					now,
					bot:IsMagicImmune() and "yes" or "no",
					probe.why,
					probe.item ~= nil and not probe.item:IsNull() and probe.item:GetCooldownTimeRemaining() or -1
				)
			)
		end
	end
	if probe ~= nil or bot:IsMagicImmune() or bot:IsInvulnerable() then
		return false
	end
	if (bot._bexBkbFails or 0) >= 2 and now - (bot._bexBkbFailAt or -999) < 30 then
		return false
	end
	local silenced, rooted = bot:IsSilenced(), bot:IsRooted()
	if not (silenced or rooted) then
		return false
	end
	if bot.IsMuted ~= nil and bot:IsMuted() then
		return false
	end
	if bot:HasModifier("modifier_doom_bringer_doom") or bot:HasModifier("modifier_doom_bringer_doom_aura_enemy") then
		return false
	end
	local item = Fu.IsItemAvailable("item_black_king_bar")
	if item == nil or item:IsNull() or not item:IsFullyCastable() then
		return false
	end
	local close, near = 0, 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), 1300) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			near = near + 1
			if GetUnitToUnitDistance(bot, enemy) <= 600 then
				close = close + 1
			end
		end
	end
	local why = nil
	if silenced and close >= 2 then
		why = "silenced"
	elseif rooted and near >= 1 and bot._bexShriek == nil then
		why = "rooted"
	end
	if why == nil then
		return false
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f bex bkb why=%s mode=%d enemies=%d close=%d hp=%.2f mass=yes",
			now,
			why,
			bot:GetActiveMode(),
			near,
			close,
			Fu.GetHP(bot)
		)
	)
	bot._bexBkbProbe = { at = now, why = why, item = item }
	X.NoteShriekOrder("bkb")
	bot:Action_UseAbility(item)
	return true
end

-- The item think's blink-initiate (ability_item_usage_generic.lua) asks this first (game 129: it blinked Bex in with
-- stronger=true at 2v2 and 3v3, three deaths). Only with The Howling Mass ready and the gate at the target open.
function X.BlinkInitiateGate(target)
	local why = nil
	if X.MassBlinkBusy() then
		-- The mass-blink opener orders its own blink 1.5s after the Mass: no second blink.
		why = "mass-blink"
	elseif
		context ~= nil
		and bot._bexGroup ~= nil
		and X.MassBlinkCheck(bot._bexGroup, DotaTime() < (bot._hardRetreatUntil or -1))
	then
		-- The opener applies (the hero think may not have run yet this frame): the Mass first, from out here.
		why = "mass-blink-first"
	elseif not Fu.CanCastAbility(howlingMassAbility) then
		why = "no-mass"
	else
		local info = X.GateAt(target:GetLocation(), 0)
		why = info.gate
	end
	if why ~= nil then
		X.Log("blink-gate", 5, "blink-gate skip why=%s target=%s", why, Short(target))
		return false
	end
	return true
end
bot._blinkInitiateGate = X.BlinkInitiateGate
bot._bexRetreatBreak = X.RetreatBreak

return X
