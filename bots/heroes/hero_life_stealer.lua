-- Life Stealer: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local InfestProbe = require(GetScriptDirectory() .. "/lib/systems/infest_probe")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 10, 0 }, ["t15"] = { 10, 0 }, ["t10"] = { 10, 0 } }
-- Feast maxed first, Rage second, Open Wounds last (Dotabuff most picked order). Infest at 6/12/18.
local tAllAbilityBuildList = { { 3, 2, 3, 1, 3, 6, 3, 1, 1, 1, 6, 2, 2, 2, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- (#14) Blink Dagger after Radiance and Armlet in every position (tools/item-builds/pins.json): he cannot Infest an ally,
-- so nothing else brings him to a target (maintainer, 2026-12-25: "sure let's try blink on LS"). Only 4 to 10% of the
-- players buy it on him. Six slots: it takes the place of Sange and Yasha (positions 1 to 3) or Vladmir's Offering.
-- items.txt: 1200 range, 15 s cooldown, blocked for 3 s by damage from a hero: it starts fights, it rarely saves him.
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 111,805 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_double_branches",
	"item_magic_wand",
	"item_phase_boots",
	"item_radiance",
	"item_armlet",
	"item_blink",
	"item_ultimate_scepter",
	"item_basher",
	"item_berserkers_sabatons",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_nullifier",
	"item_desolator",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 1,041 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_branches",
	"item_bracer",
	"item_magic_wand",
	"item_phase_boots",
	"item_armlet",
	"item_radiance",
	"item_blink",
	"item_basher",
	"item_ultimate_scepter",
	"item_berserkers_sabatons",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_maelstrom",
	"item_skadi",
	"item_mjollnir",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 11,606 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_gauntlets",
	"item_double_branches",
	"item_bracer",
	"item_magic_wand",
	"item_phase_boots",
	"item_radiance",
	"item_blink",
	"item_basher",
	"item_ultimate_scepter",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_maelstrom",
	"item_skadi",
	"item_mjollnir",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4 has 739 matches, built from pos 5 (1,545) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_quelling_blade",
	"item_gauntlets",
	"item_branches",
	"item_circlet",
	"item_bracer",
	"item_magic_wand",
	"item_phase_boots",
	"item_radiance",
	"item_armlet",
	"item_blink",
	"item_basher",
	"item_ultimate_scepter",
	"item_berserkers_sabatons",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_manta",
	"item_desolator",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 1,545 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_quelling_blade",
	"item_gauntlets",
	"item_branches",
	"item_circlet",
	"item_bracer",
	"item_magic_wand",
	"item_phase_boots",
	"item_radiance",
	"item_armlet",
	"item_blink",
	"item_basher",
	"item_ultimate_scepter",
	"item_berserkers_sabatons",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_manta",
	"item_desolator",
	"item_aghanims_shard",
	"item_moon_shard",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_mid" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
local botTarget, unused1, unused2
local nearbyAllies, nearbyEnemies
-- (#14) Infest goes on creeps, and with Aghanim's Scepter on an enemy hero, who throws him out after 4 seconds. Never
-- on an allied hero: inside one the engine calls none of his functions but ItemPurchaseThink, and it does not carry out
-- a Consume ordered from there. All five stays in the logs ended only when the host died, after 2.2 to 13.5 minutes.
--
-- An escape goes into the nearest lane creep (X.PickEscapeHost), and he does not leave it by himself below this share
-- of HP.
local ESCAPE_DONE_HP = 0.9
-- He flees into a creep only below this share of HP. Live game c8b4b8f, t=922 (maintainer: "LS still cant move infested
-- creep and won;t come out for a long time"): five enemies near could have killed him within 5 s, so he went into one of
-- our siege creeps at 100% HP, not hit once, and sat out 44 s of the fight at the mid T1. In games 252 and 253 the
-- stays that began at 76% HP or more healed him by 16 to 19%, those at 14 to 22% are what the spell is for. A choice.
local ESCAPE_START_HP = 0.5
local ESCAPE_HOST_RANGE = 777
-- One of our own creeps is a host only when it dies by itself within this time (seconds, X.OwnHostSeconds). The enemies
-- kill one of theirs soon (5 to 23 s in games 252 and 253), because it is on his team while he is inside. One of ours
-- may live on: in game 253, at Infest level 3, he went into a healthy flagbearer at t=2640 and was still in it when the
-- game ended 186 s later. A death would have been shorter. From half his health he is healed after about 20 s at
-- level 1, so a longer stay is only waiting. The number is a choice.
local OWN_HOST_SECONDS = 45
-- The running stay, for the log and for the escape rule. It is on the bot handle because MinionThink runs in another
-- copy of this file.
local function say(text, ...)
	print(string.format("[SHy-LIFESTEALER] t=%.0f life_stealer " .. text, DotaTime(), ...))
end
function X.IsEscapeStay()
	local stay = bot._infestStay
	return stay ~= nil and stay.escape
end
-- With every Infest order; it repeats while he walks to the host. escape: { besideEnemy }, see X.PickEscapeHost, or
-- nil. The `infest` line proves the order, not the cast (game 251: one of three orders became a stay). It ends in one
-- `infest-out` when he got in, or one `infest-lost` when he did not. Another creep picked on the way is a new `infest`
-- line of the same escape.
function X.NoteInfest(host, escape)
	local now = DotaTime()
	local distance = GetUnitToUnitDistance(bot, host)
	local stay = bot._infestStay
	if stay == nil or stay.host ~= host then
		local kind = "enemy"
		if host:IsHero() then
			kind = "hero"
		elseif host:GetTeam() == bot:GetTeam() then
			kind = "own"
		elseif host:GetTeam() == TEAM_NEUTRAL then
			kind = "neutral"
		end
		stay = {
			host = host,
			unitName = host:GetUnitName(),
			name = (string.gsub(host:GetUnitName(), "^npc_dota_", "")),
			kind = kind,
			hp = Fu.GetHP(bot),
			escape = escape ~= nil,
			deaths = GetHeroDeaths(bot:GetPlayerID()),
			startAt = now,
			dist0 = distance,
			tries = 0,
			thinks = 0,
		}
		bot._infestStay = stay
		say(
			"infest host=%s kind=%s hp=%.2f escape=%s besideEnemy=%d dist=%.0f",
			stay.name,
			kind,
			stay.hp,
			stay.escape and "yes" or "no",
			escape ~= nil and escape.besideEnemy or 0,
			distance
		)
	end
	stay.orderAt, stay.skillsAt, stay.dist = now, now, distance
	stay.home0, stay.from = GetUnitToLocationDistance(host, Fu.GetTeamFountain()), host:GetLocation()
end
-- From MinionThink of the creep he is inside of. consume: yes (the creep can use it now), no (it has the spell but
-- cannot use it now) or none (it has no such spell).
function X.NoteCreepThink(creep, botHp, consume)
	local stay = bot._infestStay
	if stay == nil then
		return
	end
	stay.thinks, stay.thinkAt = stay.thinks + 1, DotaTime()
	stay.home = GetUnitToLocationDistance(creep, Fu.GetTeamFountain())
	stay.moved = GetUnitToLocationDistance(creep, stay.from)
	stay.hostHp = Fu.GetHP(creep)
	if stay.thinks == 1 then
		say(
			"infest-creep-thinks host=%s kind=%s secs=%.1f hp=%.2f consume=%s",
			stay.name,
			stay.kind,
			DotaTime() - stay.skillsAt,
			botHp,
			consume
		)
	end
end
-- With every order to come out. byUnit: who was told to use Consume, "creep" or "hero". An order that works needs one
-- try or two; by=consume after many of them (game 252: 35 and 12) means that the creep died in the meantime.
function X.NoteInfestExit(why, byUnit)
	local stay = bot._infestStay
	if stay ~= nil then
		stay.tries, stay.why, stay.byUnit, stay.exitAt = stay.tries + 1, why, byUnit, DotaTime()
	end
end
-- Dead, or out of sight.
local function isHostGone(stay)
	return stay.host:IsNull() or not stay.host:IsAlive()
end
-- From his skill think, which does not run inside an allied hero: a silence of a second or more is the stay (secs=).
-- Should it run inside a creep, the stay goes on while his modifier or a think of the creep shows it.
-- home0= and home=: how far the host was from our fountain when he went in, and at its last think (without a think: how
-- far he is when he is out). moved=: how far from the place where he went in. An enemy lane creep may walk toward our
-- side by itself, so only thinks= above 0 with it shows that he steered. hostHp=: the creep's share of HP at its last
-- think (-1: it had none), at most 0.3 s before the end: low, it died with him inside; high, an order brought him out.
function X.NoteInfestEnd(infestCooldown)
	local stay = bot._infestStay
	if stay == nil or bot:HasModifier("modifier_life_stealer_infest") then
		return
	end
	local now = DotaTime()
	-- The creep is his unit only while he is inside. It thinks every 0.3 s.
	if stay.thinkAt ~= nil and now - stay.thinkAt < 0.6 and not isHostGone(stay) then
		return
	end
	local silent = now - stay.skillsAt
	-- The cooldown tells a stay from an order that never landed. It runs while he is inside (game 251: 79 after a
	-- second), and a stay can outlast it (80 / 65 / 50 s, 20 with Scepter): 15 s of silence are a stay too, unless he
	-- died in them.
	local wasInside = infestCooldown > 0 or silent >= 15 and GetHeroDeaths(bot:GetPlayerID()) == stay.deaths
	if silent >= 1.0 and wasInside then
		local by = "itself"
		if stay.exitAt ~= nil and now - stay.exitAt <= 1.0 then
			by = "consume"
		elseif isHostGone(stay) then
			by = "host-died"
		end
		say(
			"infest-out host=%s kind=%s secs=%.1f by=%s why=%s tries=%d hp0=%.2f hp=%.2f hostHp=%.2f moved=%.0f home0=%.0f "
				.. "home=%.0f thinks=%d byUnit=%s",
			stay.name,
			stay.kind,
			silent,
			by,
			stay.why or "-",
			stay.tries,
			stay.hp,
			Fu.GetHP(bot),
			stay.hostHp or -1,
			stay.moved or GetUnitToLocationDistance(bot, stay.from),
			stay.home0,
			stay.home or GetUnitToLocationDistance(bot, Fu.GetTeamFountain()),
			stay.thinks,
			stay.byUnit or "-"
		)
		bot._infestStay = nil
	elseif now - stay.orderAt > 5.0 then
		-- No stay. dropped: the escape was over, or another order replaced this one on the way. short-stay: the
		-- cooldown runs, so he was inside, for less than a second. dist0= and dist=: how far the host was at the first
		-- and at the last order (cast range 150).
		local why = "dropped"
		if infestCooldown > 0 then
			why = "short-stay"
		elseif GetHeroDeaths(bot:GetPlayerID()) ~= stay.deaths then
			why = "died"
		elseif isHostGone(stay) then
			why = "host-gone"
		end
		say(
			"infest-lost host=%s kind=%s escape=%s why=%s secs=%.1f dist0=%.0f dist=%.0f",
			stay.name,
			stay.kind,
			stay.escape and "yes" or "no",
			why,
			stay.orderAt - stay.startAt,
			stay.dist0,
			stay.dist
		)
		bot._infestStay = nil
	else
		-- On his way to the host.
		stay.skillsAt = now
		if Fu.IsValid(stay.host) then
			stay.home0 = GetUnitToLocationDistance(stay.host, Fu.GetTeamFountain())
			stay.from = stay.host:GetLocation()
		end
	end
end
-- Is this unit of his the creep he is inside of? The game files name Consume only among his own abilities, so the creep
-- may not have it. Then its name tells: he builds nothing else that gives him a creep. Not
-- modifier_life_stealer_infest: no log has shown that it reads on him while he is inside. An illusion of him has the
-- spell and is no host.
function X.IsHost(unit, unitConsume)
	local stay = bot._infestStay
	return not unit:IsIllusion() and (unitConsume ~= nil or stay ~= nil and stay.unitName == unit:GetUnitName())
end
-- The order to come out: "creep" or "hero", who got it, or nil when neither can use Consume. Nobody knows which of the
-- two the engine takes (his own was never cast from the think of an allied host, game 251): the creep first, he when
-- the creep cannot, and after three tries they take turns.
function X.OrderConsume(creep, creepConsume, why)
	local stay = bot._infestStay
	local tries = stay ~= nil and stay.tries or 0
	local botConsume = bot:GetAbilityByName("life_stealer_consume")
	local botCan = Fu.CanCastAbility(botConsume)
	local isBotsTurn = botCan and tries >= 3 and tries % 2 == 1
	local byUnit = nil
	if creepConsume ~= nil and creepConsume:IsFullyCastable() and not isBotsTurn then
		byUnit = "creep"
		creep:Action_UseAbility(creepConsume)
	elseif botCan then
		byUnit = "hero"
		bot:Action_UseAbility(botConsume)
	end
	if byUnit ~= nil then
		X.NoteInfestExit(why, byUnit)
		bot._infestTime = nil
	end
	return byUnit
end
-- The creep's walk, while no order has moved one yet (games 252 to 254): each stay tries the ways an order can be given,
-- WALK_TRY_SECONDS each. "control": life_stealer_control, if the creep or he has it. "none" shows what the creep does by
-- itself. infest-try gained=: how much nearer it came to where it was sent; a creep that obeys gains about 1300 in 4 s
-- (creep speed 325).
local WALK_WAYS = { "move", "control", "none", "direct", "attack", "hero", "push" }
local WALK_TRY_SECONDS = 4
function X.WalkHost(creep, target)
	local control, controller = creep:GetAbilityByName("life_stealer_control"), creep
	if control == nil then
		control, controller = bot:GetAbilityByName("life_stealer_control"), bot
	end
	local stay = bot._infestStay
	local way = "move"
	if stay ~= nil then
		local now = DotaTime()
		local try = stay.walkTry
		if try == nil or now - try.at >= WALK_TRY_SECONDS then
			local index = 1
			if try ~= nil then
				say(
					"infest-try way=%s secs=%.1f gained=%.0f host=%s kind=%s",
					try.way,
					now - try.at,
					try.dist - GetUnitToLocationDistance(creep, try.target),
					stay.name,
					stay.kind
				)
				index = try.index % #WALK_WAYS + 1
				if WALK_WAYS[index] == "control" and control == nil then
					index = index + 1
				end
			end
			try = { index = index, way = WALK_WAYS[index], at = now, target = target }
			try.dist = GetUnitToLocationDistance(creep, target)
			stay.walkTry = try
		end
		way = try.way
	end
	if way == "move" then
		creep:Action_MoveToLocation(target)
	elseif way == "control" then
		controller:Action_UseAbility(control)
	elseif way == "direct" then
		creep:Action_MoveDirectly(target)
	elseif way == "attack" then
		creep:Action_AttackMove(target)
	elseif way == "hero" then
		bot:Action_MoveToLocation(target)
	elseif way == "push" then
		creep:ActionPush_MoveToLocation(target)
	end
end
-- The creep he is inside of gets this think, an enemy's and one of ours (game 252). The game text says of an enemy's
-- or a neutral one that "he can take control of the unit's ability to move and attack", but a bot's orders did nothing.
-- An enemy creep was told to walk home for 23 s and ended 306 farther from our fountain. In two stays he and the creep
-- got 47 Consume orders, and he came out after 23 and 33 s, at full HP. So nobody steers it, and he stays in until it
-- dies. An enemy creep is on his team by then, and the enemy heroes hit it. The orders stay here in case they work at
-- another moment: `infest-out` with one or two tries= and a high hostHp=, or with home= well below home0=, would show it.
function X.MinionThink(hMinionUnit)
	local creepConsume = hMinionUnit:GetAbilityByName("life_stealer_consume")
	if not X.IsHost(hMinionUnit, creepConsume) then
		Minion.MinionThink(hMinionUnit)
		return
	end
	local botHp = Fu.GetHP(bot)
	local creepCan = creepConsume ~= nil and creepConsume:IsFullyCastable()
	X.NoteCreepThink(hMinionUnit, botHp, creepConsume == nil and "none" or creepCan and "yes" or "no")
	pcall(InfestProbe.Note, "bot", bot, hMinionUnit)
	-- Real heroes: an enemy's illusions made him come out next to them.
	local enemyCount = #Fu.GetEnemiesNearLoc(hMinionUnit:GetLocation(), 1200)
	-- Fit to fight: he comes out next to an enemy hero, and the creep walks to a team fight. After an escape that takes
	-- more, or he would be back with the heroes who chased him.
	local isEscape = X.IsEscapeStay()
	local fightHp = isEscape and ESCAPE_DONE_HP or 0.5
	if not bot._infestTime then
		bot._infestTime = DotaTime()
	end
	local infestDuration = DotaTime() - bot._infestTime
	local why = nil
	if botHp > 0.9 and hMinionUnit:HasModifier("modifier_fountain_aura_buff") then
		why = "fountain"
	elseif enemyCount > 0 and botHp > fightHp then
		why = "enemies"
	elseif botHp > 0.95 and infestDuration > 2 then
		why = "healed"
	end
	-- An order to him leaves the creep free to walk on.
	if why ~= nil and X.OrderConsume(hMinionUnit, creepConsume, why) == "creep" then
		return
	end
	-- Chased, the creep walks home even without a Consume it can use: the shared think attacks the nearest enemy hero.
	local isChased = isEscape and enemyCount > 0
	if not creepCan and not isChased then
		Minion.MinionThink(hMinionUnit)
		return
	end
	local teamFightLocation = botHp > fightHp and not isChased and Fu.GetTeamFightLocation(bot)
	X.WalkHost(hMinionUnit, teamFightLocation or Fu.GetTeamFountain())
end
local rageAbility = SafeAbility(bot:GetAbilityByName("life_stealer_rage"), "life_stealer_rage", "life_stealer")
local openWoundsAbility =
	SafeAbility(bot:GetAbilityByName("life_stealer_open_wounds"), "life_stealer_open_wounds", "life_stealer")
local infestAbility = SafeAbility(bot:GetAbilityByName("life_stealer_infest"), "life_stealer_infest", "life_stealer")
local consumeAbility = SafeAbility(bot:GetAbilityByName("life_stealer_consume"), "life_stealer_consume", "life_stealer")
local rageDesire
local openWoundsDesire, openWoundsTarget
local infestDesire, infestTarget, infestEscape
local consumeDesire
local isAttacking = false
local hpRatio
local isGoingOnSomeone
local isRetreating
function X.SkillsComplement()
	rageAbility = SafeAbility(bot:GetAbilityByName("life_stealer_rage"), "life_stealer_rage", "life_stealer")
	openWoundsAbility =
		SafeAbility(bot:GetAbilityByName("life_stealer_open_wounds"), "life_stealer_open_wounds", "life_stealer")
	infestAbility = SafeAbility(bot:GetAbilityByName("life_stealer_infest"), "life_stealer_infest", "life_stealer")
	consumeAbility = SafeAbility(bot:GetAbilityByName("life_stealer_consume"), "life_stealer_consume", "life_stealer")
	X.NoteInfestEnd(infestAbility:GetCooldownTimeRemaining())
	isAttacking = Fu.IsAttacking(bot)
	hpRatio = Fu.GetHP(bot)
	botTarget = Fu.GetProperTarget(bot)
	nearbyAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	nearbyEnemies = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	-- Mode flags every frame, before Consume: they were only set outside Infest (after Consume ran),
	-- so ConsiderConsume read the values from the moment he went in.
	isGoingOnSomeone = Fu.IsGoingOnSomeone(bot)
	isRetreating = Fu.IsRetreating(bot)
	consumeDesire = X.ConsiderConsume()
	if consumeDesire > 0 then
		X.NoteInfestExit("own-think", "hero")
		bot:Action_UseAbility(consumeAbility)
		return
	end
	if not bot:HasModifier("modifier_life_stealer_infest") then
		if Fu.CanNotUseAbility(bot) then
			return
		end
	end
	rageDesire = X.ConsiderRage()
	if rageDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbility(rageAbility)
		return
	end
	-- ConsiderInfest was written but never called, so Infest (datafeed: unit target) was never cast.
	infestDesire, infestTarget, infestEscape = X.ConsiderInfest()
	if infestDesire > 0 and infestTarget ~= nil then
		-- A creep stay is timed from its own order: the time of a stay that the creep's death ended was left over.
		bot._infestTime = DotaTime()
		X.NoteInfest(infestTarget, infestEscape)
		bot:Action_UseAbilityOnEntity(infestAbility, infestTarget)
		return
	end
	openWoundsDesire, openWoundsTarget = X.ConsiderOpenWounds()
	if openWoundsDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnEntity(openWoundsAbility, openWoundsTarget)
		return
	end
end
function X.ConsiderRage()
	if
		not Fu.CanCastAbility(rageAbility)
		or bot:HasModifier("modifier_life_stealer_infest")
		or bot:IsMagicImmune()
		or bot:IsInvulnerable()
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local enemiesNearBot = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
	if #enemiesNearBot > 0 then
		if bot:WasRecentlyDamagedByAnyHero(3.0) and not Fu.IsRealInvisible(bot) then
			if
				Fu.IsNotAttackProjectileIncoming(bot, 350)
				or Fu.IsWillBeCastUnitTargetSpell(bot, 500)
				or Fu.IsWillBeCastPointSpell(bot, 500)
			then
				-- Rage gives debuff immunity and 80% magic resistance (Valve data), so it answers an
				-- incoming spell in any fight. It needed the target out of attack range or a retreat
				-- below 55% HP, so a hex or stun cast on him in melee was never blocked.
				if isGoingOnSomeone or isRetreating or hpRatio < 0.6 then
					if DotaTime() >= (bot._rageLogAt or -999) then
						bot._rageLogAt = DotaTime() + 5
						pcall(
							print,
							string.format(
								"[SHy-LIFESTEALER] t=%.0f rage vs incoming spell hp=%.2f",
								DotaTime(),
								hpRatio
							)
						)
					end
					return BOT_ACTION_DESIRE_HIGH
				end
			end
			if Fu.IsStunProjectileIncoming and Fu.IsStunProjectileIncoming(bot, 550) then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
		if isGoingOnSomeone or isRetreating and not Fu.IsRealInvisible(bot) then
			if bot:IsRooted() then
				if isRetreating then
					return BOT_ACTION_DESIRE_HIGH
				elseif
					isGoingOnSomeone
					and Fu.IsValidTarget(botTarget)
					and not Fu.IsInRange(bot, botTarget, bot:GetAttackRange())
				then
					return BOT_ACTION_DESIRE_HIGH
				end
			end
			enemiesNearBot = Fu.GetEnemiesNearLoc(bot:GetLocation(), 600)
			if
				bot:IsSilenced()
				and #enemiesNearBot >= 2
				and isGoingOnSomeone
				and not bot:HasModifier("modifier_item_mask_of_madness_berserk")
			then
				return BOT_ACTION_DESIRE_HIGH
			end
			local alliesNearBot = Fu.GetAlliesNearLoc(bot:GetLocation(), 1200)
			if
				#enemiesNearBot >= #alliesNearBot
				and hpRatio < 0.6
				and Fu.IsValidHero(enemiesNearBot[1])
				and (Fu.IsChasingTarget(enemiesNearBot[1], bot) or enemiesNearBot[1]:GetAttackTarget() == bot)
			then
				return BOT_ACTION_DESIRE_HIGH
			end
			if
				#enemiesNearBot >= 3
				and Fu.IsInTeamFight(bot, 1200)
				and #Fu.GetHeroesTargetingUnit(enemiesNearBot, bot) > 0
				and not Fu.IsRealInvisible(bot)
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if
		bot:HasModifier("modifier_jakiro_macropyre_burn")
		or bot:HasModifier("modifier_lich_chainfrost_slow")
		or bot:HasModifier("modifier_crystal_maiden_freezing_field_slow")
		or bot:HasModifier("modifier_puck_coiled")
		or bot:HasModifier("modifier_skywrath_mystic_flare_aura_effect")
		or bot:HasModifier("modifier_snapfire_magma_burn_slow")
		or bot:HasModifier("modifier_sand_king_epicenter_slow")
	then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderOpenWounds()
	if not Fu.CanCastAbility(openWoundsAbility) or bot:HasModifier("modifier_life_stealer_infest") then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, openWoundsAbility:GetCastRange())
	local manaCost = openWoundsAbility:GetManaCost()
	local manaAfter = Fu.GetManaAfter(manaCost)
	local manaThreshold = Fu.GetManaThreshold(bot, manaCost, { rageAbility, infestAbility })
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			-- Added "he is hitting it": a 1v1 in melee range (no chase, one attacker) never got Open
			-- Wounds, his lifesteal and slow for the fight.
			if
				Fu.IsChasingTarget(bot, botTarget)
				or #Fu.GetHeroesTargetingUnit(nearbyAllies, botTarget) >= 2 and Fu.GetHP(botTarget) > 0.2
				or isAttacking and bot:GetAttackTarget() == botTarget and Fu.GetHP(botTarget) > 0.2
			then
				if manaAfter > manaThreshold then
					return BOT_ACTION_DESIRE_HIGH, botTarget
				end
			end
		end
	end
	if isRetreating and not Fu.IsRealInvisible(bot) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsInRange(bot, enemyHero, castRange)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and bot:WasRecentlyDamagedByHero(enemyHero, 3.0)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsDisabled(enemyHero)
				and not enemyHero:IsDisarmed()
			then
				if Fu.IsChasingTarget(enemyHero, bot) or #nearbyEnemies > #nearbyAllies and hpRatio < 0.5 then
					return BOT_ACTION_DESIRE_HIGH, enemyHero
				end
			end
		end
	end
	if
		(Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot))
		and hpRatio < 0.5
		and (manaAfter > manaThreshold or hpRatio < 0.2)
		and isAttacking
	then
		if
			Fu.IsValid(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and botTarget:IsCreep()
			and Fu.GetHP(botTarget) >= 0.75
			and not Fu.CanKillTarget(botTarget, bot:GetAttackDamage() * 4, DAMAGE_TYPE_PHYSICAL)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and Fu.GetHP(botTarget) > 0.2
			and Fu.IsHittingRoshan(bot)
			and hpRatio < 0.5
			and (manaAfter > manaThreshold or hpRatio < 0.2)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and isAttacking
			and hpRatio < 0.5
			and (manaAfter > manaThreshold or hpRatio < 0.2)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- How long one of our own creeps lives at most with him inside. Infest takes 1.5 / 0.75 / 0% of the host's maximum
-- health a second (npc_dota_hero_life_stealer.txt, creep_max_hp_drain_pct_per_second): 67 s at level 1 from full
-- health, twice that at level 2, for ever at level 3 if nobody attacks it. Within OWN_HOST_SECONDS: at most 67% of its
-- health at level 1, 33% at level 2.
function X.OwnHostSeconds(creep)
	local drain = infestAbility:GetSpecialValueFloat("creep_max_hp_drain_pct_per_second") or 0
	return drain > 0 and 100 * Fu.GetHP(creep) / drain or math.huge
end
-- He wanted to flee into a creep and every one in reach was left out: X.PickEscapeHost's counts, at most every 10 s.
function X.NoteNoHost(besideEnemy, tooLong)
	local now = DotaTime()
	if besideEnemy + tooLong == 0 or now < (bot._infestNoneAt or -math.huge) then
		return
	end
	bot._infestNoneAt = now + 10
	say("infest-none besideEnemy=%d tooLong=%d hp=%.2f", besideEnemy, tooLong, Fu.GetHP(bot))
end
-- The creep he flees into, or nil: the nearest lane creep, an enemy's or one of ours. Nobody steers it (see
-- X.MinionThink) and he stays inside until it dies, healing 2 / 3 / 4% of his HP per second. So no neutral creep: at its
-- camp it can live for minutes. Never one that stands nearer to an enemy hero than to him: he would have to run into
-- them. Nor one of ours that would live too long (OWN_HOST_SECONDS). Second and third answer, for the log: how many
-- lane creeps in reach were left out for each of the two.
function X.PickEscapeHost()
	local host, hostDistance = nil, math.huge
	local besideEnemy, tooLong = 0, 0
	local function isBesideEnemy(creep, distance)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and GetUnitToUnitDistance(enemyHero, creep) < distance
			then
				return true
			end
		end
		return false
	end
	for _, isEnemyCreep in ipairs({ true, false }) do
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(ESCAPE_HOST_RANGE, isEnemyCreep) or {}) do
			if
				Fu.IsValid(creep)
				and not creep:IsDominated()
				and not creep:HasModifier("modifier_chen_holy_persuasion")
				and not creep:HasModifier("modifier_dominated")
			then
				local distance = GetUnitToUnitDistance(bot, creep)
				if isBesideEnemy(creep, distance) then
					besideEnemy = besideEnemy + 1
				elseif not isEnemyCreep and X.OwnHostSeconds(creep) > OWN_HOST_SECONDS then
					tooLong = tooLong + 1
				elseif distance < hostDistance then
					host, hostDistance = creep, distance
				end
			end
		end
	end
	return host, besideEnemy, tooLong
end
-- Desire, target and, for an escape, { besideEnemy } (X.NoteInfest).
function X.ConsiderInfest()
	if not Fu.CanCastAbility(infestAbility) or bot:HasModifier("modifier_life_stealer_infest") then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, infestAbility:GetCastRange())
	if isGoingOnSomeone then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:HasModifier("modifier_enigma_black_hole_pull")
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
		then
			if bot:HasScepter() then
				if
					hpRatio < 0.5
					and Fu.CanCastOnTargetAdvanced(botTarget)
					and Fu.IsInRange(bot, botTarget, castRange + 300)
					and (Fu.IsCore(botTarget) or Fu.GetHP(botTarget) > 0.5)
				then
					bot.infest_target = "hero"
					return BOT_ACTION_DESIRE_HIGH, botTarget
				end
			end
		end
	end
	if isRetreating and hpRatio < ESCAPE_START_HP and not Fu.IsRealInvisible(bot) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsInRange(bot, enemyHero, 800)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not enemyHero:IsDisarmed()
			then
				if Fu.IsChasingTarget(enemyHero, bot) or #nearbyEnemies > #nearbyAllies then
					local totalEstimatedDamage = Fu.GetTotalEstimatedDamageToTarget(nearbyEnemies, bot, 5.0)
					if totalEstimatedDamage > bot:GetHealth() + bot:GetHealthRegen() * 5.0 then
						local host, besideEnemy, tooLong = X.PickEscapeHost()
						if host == nil then
							X.NoteNoHost(besideEnemy, tooLong)
							return BOT_ACTION_DESIRE_NONE, nil
						end
						bot.infest_target = "creep"
						return BOT_ACTION_DESIRE_HIGH, host, { besideEnemy = besideEnemy }
					end
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderConsume()
	if not Fu.CanCastAbility(consumeAbility) then
		return BOT_ACTION_DESIRE_NONE
	end
	-- (#14) The rule of X.MinionThink for an escape. Below this HP every way out here is next to an enemy hero.
	if X.IsEscapeStay() and hpRatio <= ESCAPE_DONE_HP then
		return BOT_ACTION_DESIRE_NONE
	end
	local consumeDamage = infestAbility:GetSpecialValueInt("damage")
	local consumeRadius = infestAbility:GetSpecialValueInt("radius")
	if not isRetreating then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanBeAttacked(enemyHero)
				and Fu.IsInRange(bot, enemyHero, consumeRadius - 100)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			then
				local alliesNearEnemy = Fu.GetAlliesNearLoc(enemyHero:GetLocation(), 1200)
				local enemiesNearEnemy = Fu.GetEnemiesNearLoc(enemyHero:GetLocation(), 1200)
				if #alliesNearEnemy >= #enemiesNearEnemy then
					if Fu.CanKillTarget(enemyHero, consumeDamage, DAMAGE_TYPE_MAGICAL) then
						return BOT_ACTION_DESIRE_HIGH
					end
				end
			end
		end
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, consumeRadius)
			and not botTarget:HasModifier("modifier_dazzle_shallow_grave")
			and not botTarget:HasModifier("modifier_enigma_black_hole_pull")
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
		then
			if hpRatio > 0.8 then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if isRetreating then
		if #nearbyEnemies == 0 and hpRatio > 0.9 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if hpRatio > 0.9 and #nearbyAllies >= #nearbyEnemies then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
return X
